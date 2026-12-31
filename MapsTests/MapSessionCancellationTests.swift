import CoreLocation
import MapKit
import XCTest
@testable import Maps

@MainActor
final class MockMapProvider: MapDataProvider, DrivingETAProvider {
    var source: MapDataSource = .appleMapKit
    private(set) var routeOrigins: [GeoPoint] = []
    var eta: DrivingETA?
    private(set) var etaRequests = 0

    func drivingETA(from origin: CLLocationCoordinate2D, to destination: Place) async throws -> DrivingETA {
        etaRequests += 1
        guard let eta else { throw MapDataError.noResults }
        return eta
    }

    var autocompleteDelay: UInt64 = 0
    var searchDelay: UInt64 = 0
    var routeDelay: UInt64 = 0
    var reverseDelay: UInt64 = 0
    var autocompleteError: Error?
    private(set) var autocompleteCancellations = 0
    var searchError: Error?
    var routeError: Error?
    var holdRoute = false
    var pendingRoute: CheckedContinuation<[PlannedRoute], Error>?
    private(set) var heldRouteReturned = false
    var holdResolve = false
    var pendingResolve: CheckedContinuation<Place, Never>?
    private(set) var centers: [GeoPoint] = []
    var autocompleteHandler: ((String) -> [SearchSuggestion])?
    var searchHandler: ((String) -> [Place])?
    var routeHandler: ((TransportMode) -> [PlannedRoute])?
    var reverseHandler: ((CLLocationCoordinate2D) -> Place)?
    var savedCategoryHandler: ((Place) throws -> Place?)?
    var suggestionCategoryHandler: ((SearchSuggestion) -> SearchSuggestion)?
    var holdSuggestionCategory = false
    var pendingCategory: CheckedContinuation<SearchSuggestion, Never>?
    private(set) var categoryRequests = 0
    private(set) var categoryCancelled = false
    private(set) var autocompleteQueries: [String] = []
    private(set) var searchQueries: [String] = []
    private(set) var routeModes: [TransportMode] = []

    func autocomplete(query: String, near coordinate: CLLocationCoordinate2D?) async throws -> [SearchSuggestion] {
        defer { if Task.isCancelled { autocompleteCancellations += 1 } }
        autocompleteQueries.append(query)
        if let autocompleteError { throw autocompleteError }
        if autocompleteDelay > 0 {
            try await Task.sleep(nanoseconds: autocompleteDelay)
        }
        try Task.checkCancellation()
        return autocompleteHandler?(query) ?? [
            SearchSuggestion(id: query, title: query, subtitle: "", point: nil, poiId: nil)
        ]
    }

    func search(query: String, near coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?) async throws -> [Place] {
        searchQueries.append(query)
        if let coordinate { centers.append(GeoPoint(coordinate)) }
        if let searchError { throw searchError }
        if searchDelay > 0 {
            try await Task.sleep(nanoseconds: searchDelay)
        }
        try Task.checkCancellation()
        return searchHandler?(query) ?? [Place.fromCoordinate(MapSession.fallbackCoordinate, name: query)]
    }

    func nearby(category: PlaceCategory, near coordinate: CLLocationCoordinate2D) async throws -> [Place] {
        try await search(query: category.title, near: coordinate, region: nil)
    }

    func resolve(_ suggestion: SearchSuggestion, near coordinate: CLLocationCoordinate2D?) async throws -> Place {
        if holdResolve { return await withCheckedContinuation { pendingResolve = $0 } }
        return Place.fromCoordinate(coordinate ?? MapSession.fallbackCoordinate, name: suggestion.title)
    }

    func lookupStructuredCategory(for place: Place) async throws -> Place? {
        try savedCategoryHandler?(place)
    }

    func lookupSuggestionCategory(_ suggestion: SearchSuggestion) async throws -> SearchSuggestion {
        categoryRequests += 1
        if holdSuggestionCategory {
            defer { categoryCancelled = Task.isCancelled }
            return await withCheckedContinuation { pendingCategory = $0 }
        }
        return suggestionCategoryHandler?(suggestion) ?? suggestion
    }

    func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async throws -> Place {
        if reverseDelay > 0 {
            try await Task.sleep(nanoseconds: reverseDelay)
        }
        try Task.checkCancellation()
        return reverseHandler?(coordinate) ?? Place.fromCoordinate(coordinate, name: "逆地理")
    }

    func routes(from origin: CLLocationCoordinate2D, to destination: Place, mode: TransportMode) async throws -> [PlannedRoute] {
        routeModes.append(mode)
        routeOrigins.append(GeoPoint(origin))
        if holdRoute {
            defer { heldRouteReturned = true }
            return try await withCheckedThrowingContinuation { pendingRoute = $0 }
        }
        if let routeError { throw routeError }
        if routeDelay > 0 {
            try await Task.sleep(nanoseconds: routeDelay)
        }
        try Task.checkCancellation()
        if let routeHandler {
            return routeHandler(mode)
        }
        return [
            PlannedRoute(
                id: mode.rawValue,
                name: mode.title,
                distanceMeters: 1000,
                durationSeconds: 300,
                coordinates: [GeoPoint(origin), destination.point],
                steps: [],
                mode: mode
            )
        ]
    }
}

@MainActor
final class MapSessionCancellationTests: XCTestCase {
    private let hangzhou = CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551)

    private func makeSession(
        provider: MockMapProvider, withFix: Bool = true, transit: MockMapProvider? = nil
    ) -> MapSession {
        let suite = "maps.session.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            XCTFail("Unable to create isolated defaults")
            return MapSession(provider: provider)
        }
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let location = LocationService(manager: nil)
        location.authorization = .authorizedWhenInUse
        let session = MapSession(
            provider: provider,
            library: LibraryStore(defaults: defaults),
            settings: SettingsStore(defaults: defaults, keychainAccount: nil),
            locationService: location,
            amapTransitProvider: transit
        )
        if withFix { location.accept(Self.fix(hangzhou)) }
        return session
    }

    private static func fix(_ coordinate: CLLocationCoordinate2D) -> CLLocation {
        CLLocation(
            coordinate: coordinate,
            altitude: 0,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            timestamp: Date()
        )
    }

    private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for state", file: file, line: line)
    }

    func testPausedBackfillDropsQueuedRerunButAllowsLaterRetry() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        let park = Place.fromCoordinate(hangzhou, name: "公园")
        let station = Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.18), name: "车站")
        var requests: [String] = []
        provider.savedCategoryHandler = { [weak session] place in
            requests.append(place.id)
            if requests.count == 1 { session?.toggleFavorite(station) }
            throw MapDataError.amapRateLimited("请求过于频繁")
        }
        session.toggleFavorite(park)
        try await waitFor { !requests.isEmpty }
        XCTAssertEqual(requests, [park.id])

        provider.savedCategoryHandler = { place in
            requests.append(place.id)
            var found = place
            found.categoryCode = "110101"
            return found
        }
        session.toggleFavorite(station) // Removing the station schedules a fresh pass for the park.
        try await waitFor { session.library.favorites.first?.categoryCode == "110101" }
        XCTAssertEqual(requests, [park.id, park.id])
    }

    func testCompletedBackfillProcessesPlaceSavedDuringLookup() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        let park = Place.fromCoordinate(hangzhou, name: "公园")
        let station = Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.18), name: "车站")
        var requests: [String] = []
        provider.savedCategoryHandler = { [weak session] place in
            requests.append(place.id)
            if requests.count == 1 { session?.toggleFavorite(station) }
            return nil
        }
        session.toggleFavorite(park)
        try await waitFor { requests.count >= 2 }
        XCTAssertEqual(requests, [park.id, station.id])
    }

    func testResolvingSuggestionKeepsFilledCategoryAfterReverseGeocode() async throws {
        var hotel = Place.fromCoordinate(hangzhou, name: "柏悦酒店")
        hotel.category = "酒店"
        hotel.categoryCode = "MKPOICategoryHotel"
        let provider = AppleMapKitProvider { _ in [hotel] }
        var suggestion = SearchSuggestion(
            id: "mk-complete-0",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: GeoPoint(hangzhou),
            poiId: nil
        )
        suggestion.category = "酒店"
        suggestion.categoryCode = "MKPOICategoryHotel"

        let place = try await provider.resolve(suggestion, near: hangzhou)
        XCTAssertEqual(place.categoryCode, "MKPOICategoryHotel")
        XCTAssertEqual(POIIconResolver.style(for: place).kind, "hotel")
    }

    func testResolvingSuggestionDoesNotBorrowAnotherPlacesCategory() async throws {
        var cafe = Place.fromCoordinate(hangzhou, name: "星巴克咖啡")
        cafe.category = "咖啡"
        cafe.categoryCode = "MKPOICategoryCafe"
        let provider = AppleMapKitProvider { _ in [cafe] }
        let suggestion = SearchSuggestion(
            id: "mk-complete-0",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: nil,
            poiId: nil
        )

        let place = try await provider.resolve(suggestion, near: hangzhou)
        XCTAssertNil(place.categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: place).kind, "place")
    }

    func testSuggestionCategoryLookupDoesNotWriteCoordinateOntoSuggestion() async throws {
        var hotel = Place.fromCoordinate(hangzhou, name: "柏悦酒店")
        hotel.category = "酒店"
        hotel.categoryCode = "MKPOICategoryHotel"
        let provider = AppleMapKitProvider { _ in [hotel] }
        let suggestion = SearchSuggestion(
            id: "mk-complete-0",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: nil,
            poiId: nil
        )
        let resolved = try await provider.lookupSuggestionCategory(suggestion)
        XCTAssertNil(resolved.point)
        XCTAssertNil(resolved.categoryCode)
    }

    func testParkCategoryRetriesMKErrorFiveAsNearbyText() async throws {
        XCTAssertEqual(MKError.Code.loadingThrottled.rawValue, 3)
        XCTAssertEqual(MKError.Code.placemarkNotFound.rawValue, 4)
        XCTAssertEqual(MKError.Code.directionsNotFound.rawValue, 5)
        let park = try XCTUnwrap(PlaceCategory.all.first { $0.id == "park" })
        let center = hangzhou
        var attempts: [String] = []
        let provider = AppleMapKitProvider { request in
            switch request {
            case .points(let poi):
                XCTAssertTrue(poi.pointOfInterestFilter?.includes(.park) == true)
                attempts.append("poi")
                throw NSError(domain: MKErrorDomain, code: 5)
            case .text(let text):
                XCTAssertEqual(text.region.center.latitude, center.latitude, accuracy: 0.001)
                attempts.append(text.naturalLanguageQuery ?? "")
                return [
                    .fromCoordinate(MapSession.fallbackCoordinate, name: "远处同名地点"),
                    .fromCoordinate(.init(latitude: 30.2841, longitude: 120.1551), name: "远"),
                    .fromCoordinate(center, name: "近")
                ]
            }
        }
        let places = try await provider.nearby(category: park, near: center)
        XCTAssertEqual(attempts, ["poi", "公园"])
        XCTAssertEqual(places.map(\.name), ["近", "远"])
    }

    func testTypedParkExpandsAfterEmptyAndFailedCategory() async throws {
        let center = hangzhou
        var spans: [Double] = []
        let provider = AppleMapKitProvider { request in
            switch request {
            case .text(let text):
                spans.append(text.region.span.latitudeDelta)
                if spans.count == 1 { return [] }
                return [.fromCoordinate(center, name: "市民公园")]
            case .points:
                throw NSError(domain: MKErrorDomain, code: 5)
            }
        }
        let places = try await provider.search(query: "公园", near: center, region: nil)
        XCTAssertEqual(places.first?.name, "市民公园")
        XCTAssertGreaterThan(try XCTUnwrap(spans.last), try XCTUnwrap(spans.first))
    }

    func testNoRetryStormWhenThrottledOrCancelled() async throws {
        for failure in [NSError(domain: MKErrorDomain, code: 3), CancellationError()] as [Error] {
            var attempts = 0
            let provider = AppleMapKitProvider { _ in
                attempts += 1
                throw failure
            }
            do {
                _ = try await provider.search(query: "公园", near: hangzhou, region: nil)
                XCTFail("Expected a failure")
            } catch is CancellationError {
                XCTAssertTrue(failure is CancellationError)
            } catch {
                XCTAssertEqual(error.localizedDescription, MapDataError.throttled.errorDescription)
            }
            XCTAssertEqual(attempts, 1)
        }
    }

    func testCompletionFailureIsQuietAndSearchCanRetry() async throws {
        let provider = MockMapProvider()
        provider.autocompleteError = NSError(domain: MKErrorDomain, code: 5)
        provider.searchError = provider.autocompleteError
        let session = makeSession(provider: provider)
        session.updateSearchText("公园")
        try await waitFor { !session.isCompleting }
        XCTAssertEqual(provider.autocompleteQueries, ["公园"])
        XCTAssertNil(session.bannerMessage)
        session.submitSearch()
        try await waitFor { !session.isSearching }
        XCTAssertEqual(session.searchError, MapDataError.searchUnavailable.errorDescription)
        XCTAssertNil(session.bannerMessage)
        provider.searchError = nil
        session.retrySearch()
        try await waitFor { !session.isSearching }
        XCTAssertNil(session.searchError)
        XCTAssertEqual(session.searchResults.first?.name, "公园")
    }

    func testEditingAndClearingCancelSubmittedSearch() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        provider.searchDelay = 120_000_000
        session.submitSearch("公园")
        try await waitFor { !provider.searchQueries.isEmpty }
        session.updateSearchText("咖啡")
        XCTAssertFalse(session.isSearching)
        session.clearSearchText()
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertTrue(session.searchResults.isEmpty)
        XCTAssertTrue(session.suggestions.isEmpty)
        XCTAssertEqual(session.panel, .search)
    }

    func testLateResolvedSuggestionCannotReplaceNewResults() async throws {
        let provider = MockMapProvider()
        provider.holdResolve = true
        let session = makeSession(provider: provider)
        session.chooseSuggestion(.init(id: "old", title: "西湖", subtitle: "", point: nil, poiId: nil))
        try await waitFor { provider.pendingResolve != nil }
        session.submitSearch("公园")
        try await waitFor { !session.isSearching }
        provider.pendingResolve?.resume(returning: .fromCoordinate(hangzhou, name: "西湖"))
        await Task.yield()
        XCTAssertNil(session.selectedPlace)
        XCTAssertEqual(session.panel, .results)
        XCTAssertEqual(session.searchResults.first?.name, "公园")
        XCTAssertTrue(session.library.recents.isEmpty)
    }

    func testChangingSourceCancelsReverseGeocodeAndReissuesSearch() async throws {
        let provider = MockMapProvider()
        provider.reverseDelay = 100_000_000
        let session = makeSession(provider: provider)
        session.beginFrequentAssignment(.slot(.school))
        session.assignFrequentUsingMapCenter()
        try await Task.sleep(for: .milliseconds(20))
        session.setDataSource(.amap)
        try await Task.sleep(for: .milliseconds(140))
        XCTAssertNil(session.library.schoolPlace)
        session.cancelFrequentAssignment()
        provider.searchDelay = 150_000_000
        session.submitSearch("公园")
        try await waitFor { provider.searchQueries.count == 1 }
        session.setDataSource(.appleMapKit)
        try await waitFor { !session.isSearching }
        XCTAssertEqual(provider.searchQueries, ["公园", "公园"])
        XCTAssertEqual(session.searchResults.first?.name, "公园")
    }

    func testMapKitSuggestionUsesResolvedProviderCategoryRatherThanName() async throws {
        let provider = MockMapProvider()
        provider.autocompleteHandler = { _ in
            [SearchSuggestion(id: "mk-complete-0", title: "柏悦酒店", subtitle: "杭州", point: nil, poiId: nil)]
        }
        provider.suggestionCategoryHandler = { suggestion in
            var resolved = suggestion
            resolved.category = "酒店"
            resolved.categoryCode = "MKPOICategoryHotel"
            return resolved
        }
        let session = makeSession(provider: provider)
        session.updateSearchText("柏悦")
        try await waitFor { session.suggestions.first?.categoryCode == "MKPOICategoryHotel" }
        XCTAssertEqual(POIIconResolver.style(for: session.suggestions[0]).kind, "hotel")
        XCTAssertEqual(session.suggestions[0].title, "柏悦酒店")
    }

    func testDebounceCoalescesTypingAndWhitespaceOnlyEdits() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        for text in ["西", "西湖", " 西湖 "] { session.updateSearchText(text) }
        try await waitFor { !session.isCompleting }
        session.updateSearchText("西湖 ")
        XCTAssertFalse(session.isCompleting)
        XCTAssertEqual(provider.autocompleteQueries, ["西湖"])
        XCTAssertEqual(session.searchText, "西湖 ")
        XCTAssertEqual(session.suggestions.first?.title, "西湖")
        session.collapseHome()
    }

    func testBackgroundCancelsAutocompleteAndResumesOnlyLatestFragment() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        provider.autocompleteDelay = 5_000_000_000
        session.updateSearchText("西")
        try await waitFor { provider.autocompleteQueries == ["西"] }
        session.setBackgrounded(true)
        try await waitFor { provider.autocompleteCancellations == 1 }
        provider.autocompleteDelay = 0
        session.updateSearchText("西湖")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(provider.autocompleteQueries, ["西"])
        XCTAssertTrue(session.suggestions.isEmpty)
        session.setBackgrounded(false)
        session.setBackgrounded(false)
        try await waitFor { !session.isCompleting }
        XCTAssertEqual(provider.autocompleteQueries, ["西", "西湖"])
        XCTAssertEqual(session.suggestions.first?.title, "西湖")
        session.collapseHome()
    }

    func testForegroundDoesNotReplayFinishedCategoryMissOrCancelExplicitSearch() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        session.updateSearchText("西湖")
        try await waitFor { provider.categoryRequests == 1 }
        session.setBackgrounded(true)
        session.setBackgrounded(false)
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertEqual(provider.categoryRequests, 1)
        XCTAssertEqual(provider.autocompleteQueries, ["西湖"])
        provider.searchDelay = 80_000_000
        session.submitSearch()
        try await waitFor { !provider.searchQueries.isEmpty }
        session.setBackgrounded(true)
        session.setBackgrounded(false)
        try await waitFor { !session.isSearching }
        XCTAssertEqual(provider.searchQueries, ["西湖"])
        XCTAssertEqual(session.searchResults.first?.name, "西湖")
    }

    func testForegroundResumesAtInterruptedSuggestionAfterCategoryMiss() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        provider.autocompleteHandler = { query in
            ["甲", "乙"].map { SearchSuggestion(id: $0, title: query + $0, subtitle: "", point: nil, poiId: nil) }
        }
        var completed: [String] = []
        provider.suggestionCategoryHandler = { [weak provider] suggestion in
            completed.append(suggestion.title)
            if completed.count == 1 { provider?.holdSuggestionCategory = true }
            return suggestion
        }
        session.updateSearchText("西")
        try await waitFor { provider.pendingCategory != nil }
        let interrupted = try XCTUnwrap(provider.pendingCategory)
        session.setBackgrounded(true)
        provider.holdSuggestionCategory = false
        session.setBackgrounded(false)
        interrupted.resume(returning: session.suggestions[1])
        try await waitFor { completed.contains("西乙") }
        XCTAssertEqual(completed, ["西甲", "西乙"])
        XCTAssertEqual(provider.categoryRequests, 3)

        session.updateSearchText("湖")
        try await waitFor { completed.contains("湖乙") }
        XCTAssertEqual(completed.suffix(2), ["湖甲", "湖乙"])
        session.collapseHome()
    }

    func testStaleCategoryCannotPopulateNextFragmentOrCache() async throws {
        let provider = MockMapProvider()
        let suggestion = SearchSuggestion(id: "1", title: "西湖", subtitle: "杭州", point: nil, poiId: nil)
        provider.autocompleteHandler = { _ in [suggestion] }
        provider.holdSuggestionCategory = true
        let session = makeSession(provider: provider)
        session.updateSearchText("西")
        try await waitFor { provider.pendingCategory != nil }
        session.updateSearchText("西湖")
        provider.holdSuggestionCategory = false
        var old = suggestion
        old.categoryCode = "MKPOICategoryPark"
        provider.pendingCategory?.resume(returning: old)
        try await waitFor { provider.categoryCancelled && !session.isCompleting }
        XCTAssertEqual(session.suggestions, [suggestion])
        XCTAssertEqual(POIIconResolver.style(for: try XCTUnwrap(session.suggestions.first)).symbolName, "mappin")
        session.collapseHome()
    }

    func testSameTextDifferentPOIsDoNotShareCategories() async throws {
        let provider = MockMapProvider()
        provider.autocompleteHandler = { id in
            [SearchSuggestion(id: id, title: "广场", subtitle: "杭州", point: nil, poiId: id)]
        }
        provider.suggestionCategoryHandler = {
            var result = $0
            if result.poiId == "a" { result.categoryCode = "110101" }
            return result
        }
        let session = makeSession(provider: provider)
        session.updateSearchText("a")
        try await waitFor { session.suggestions.first?.categoryCode == "110101" }
        session.updateSearchText("b")
        try await waitFor { provider.categoryRequests == 2 }
        XCTAssertNil(session.suggestions.first?.categoryCode)
        session.collapseHome()
    }

    func testClearingSearchDropsStaleAutocomplete() async throws {
        let provider = MockMapProvider()
        provider.autocompleteDelay = 250_000_000
        provider.autocompleteHandler = { query in
            [SearchSuggestion(id: query, title: "结果-\(query)", subtitle: "", point: nil, poiId: nil)]
        }
        let session = makeSession(provider: provider)
        session.updateSearchText("咖啡")
        try await Task.sleep(nanoseconds: 50_000_000)
        session.clearSearchText()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertTrue(session.suggestions.isEmpty)
        XCTAssertEqual(session.searchText, "")
    }

    func testNewerSearchWinsOverSlowerPreviousQuery() async throws {
        let provider = MockMapProvider()
        provider.searchHandler = { query in
            [Place.fromCoordinate(MapSession.fallbackCoordinate, name: query)]
        }
        let session = makeSession(provider: provider)
        provider.searchDelay = 300_000_000
        session.submitSearch("旧查询")
        try await Task.sleep(nanoseconds: 40_000_000)
        provider.searchDelay = 20_000_000
        session.submitSearch("新查询")
        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertEqual(session.searchResults.first?.name, "新查询")
        XCTAssertFalse(session.isSearching)
    }

    func testSwitchingTransportModeIgnoresStaleRoute() async throws {
        let provider = MockMapProvider()
        provider.routeDelay = 280_000_000
        let session = makeSession(provider: provider)
        let destination = Place.fromCoordinate(.init(latitude: 31.24, longitude: 121.49), name: "目的地")
        session.selectedPlace = destination
        session.panel = .directions
        session.transportMode = .driving
        session.planRoutes()
        try await Task.sleep(nanoseconds: 40_000_000)
        session.transportMode = .walking
        XCTAssertTrue(session.isPlanningRoute)
        XCTAssertTrue(session.routes.isEmpty)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(session.routes.first?.mode, .walking)
        XCTAssertEqual(session.selectedRoute?.name, "步行")
        XCTAssertFalse(session.isPlanningRoute)
        XCTAssertNil(session.routeError)
    }

    func testEndingDirectionsClearsRouteStateAndIgnoresLateResponse() async throws {
        let provider = MockMapProvider()
        provider.routeDelay = 250_000_000
        let session = makeSession(provider: provider)
        session.selectedPlace = Place.fromCoordinate(.init(latitude: 31.24, longitude: 121.49), name: "目的地")
        session.panel = .directions
        session.planRoutes()
        try await Task.sleep(nanoseconds: 40_000_000)
        session.collapseHome()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertTrue(session.routes.isEmpty)
        XCTAssertNil(session.routeError)
        XCTAssertFalse(session.isPlanningRoute)
        XCTAssertEqual(session.panel, .home)
        XCTAssertNil(session.selectedPlace)
    }

    func testCancelledFrequentAssignmentDoesNotSelectPlace() async throws {
        let provider = MockMapProvider()
        provider.reverseDelay = 250_000_000
        let session = makeSession(provider: provider)
        session.beginFrequentAssignment(.slot(.home))
        session.assignFrequentUsingMapCenter()
        session.cancelFrequentAssignment()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertNil(session.frequentAssignment)
        XCTAssertNil(session.selectedPlace)
        XCTAssertNil(session.library.homePlace)
        XCTAssertEqual(session.panel, .home)
    }

    func testFirstFixRefreshesNearbySearchAndPanCancelsPendingRecenter() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider, withFix: false)
        session.submitSearch("公园")
        try await waitFor { !session.isSearching }
        session.locationService.accept(Self.fix(hangzhou))
        try await waitFor { !session.isSearching }
        XCTAssertEqual(provider.centers.last, GeoPoint(hangzhou))
        XCTAssertEqual(provider.centers.count, 2)

        let waiting = makeSession(provider: provider, withFix: false)
        waiting.detent = .large
        let previous = waiting.cameraPosition
        waiting.recenterOnUser()
        XCTAssertEqual(waiting.detent, .medium)
        XCTAssertEqual(waiting.cameraPosition, previous)
        waiting.userDidPanMap()
        waiting.locationService.accept(Self.fix(hangzhou))
        XCTAssertEqual(waiting.followMode, .none)
        XCTAssertEqual(waiting.cameraPosition, previous)
    }

    func testRecenterUsesNativeTrackingWithoutPerFixCameraWrites() throws {
        let session = makeSession(provider: MockMapProvider(), withFix: false)
        session.visibleRegion = MKCoordinateRegion(center: hangzhou, latitudinalMeters: 800, longitudinalMeters: 800)
        session.detent = .large
        session.recenterOnUser()
        session.locationService.accept(Self.fix(hangzhou))
        XCTAssertEqual(session.detent, .medium)
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
        let fallback = try XCTUnwrap(session.cameraPosition.fallbackPosition?.region)
        XCTAssertEqual(fallback.center.latitude, hangzhou.latitude, accuracy: 0.0001)
        session.recenterOnUser()
        XCTAssertTrue(session.cameraPosition.followsUserHeading)
        let before = session.cameraPosition
        let distanceFix = session.locationService.distanceLocation
        session.locationService.accept(Self.fix(.init(latitude: 30.27415, longitude: 120.1551)))
        XCTAssertEqual(session.cameraPosition, before)
        XCTAssertEqual(session.locationService.distanceLocation, distanceFix)
        XCTAssertEqual(session.locationService.coordinate?.latitude, 30.27415)
        session.userDidPanMap()
        XCTAssertEqual(session.followMode, .none)
        XCTAssertEqual(session.cameraPosition, before)
    }

    func testRecenterTakesPriorityOverPendingSearchAndRoute() async throws {
        let provider = MockMapProvider()
        provider.searchDelay = 100_000_000
        provider.routeDelay = 100_000_000
        let session = makeSession(provider: provider)
        session.submitSearch("公园")
        session.recenterOnUser()
        try await waitFor { !session.isSearching }
        XCTAssertFalse(session.searchResults.isEmpty)
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
        session.startDirections(to: try XCTUnwrap(session.searchResults.first))
        session.recenterOnUser()
        try await waitFor { !session.isPlanningRoute }
        XCTAssertFalse(session.routes.isEmpty)
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
    }

    func testFrequentPlacesUseCenterCurrentAndSearch() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        let center = GeoPoint(session.visibleRegion.center)
        session.beginFrequentAssignment(.slot(.home))
        session.assignFrequentUsingMapCenter()
        try await waitFor { session.library.homePlace != nil }
        XCTAssertEqual(session.library.homePlace?.point, center)
        session.beginFrequentAssignment(.slot(.work))
        session.assignFrequentUsingCurrentLocation()
        try await waitFor { session.library.workPlace != nil }
        XCTAssertEqual(session.library.workPlace?.point, GeoPoint(hangzhou))
        session.beginFrequentAssignment(.slot(.school))
        session.submitSearch("学校")
        try await waitFor { !session.isSearching }
        session.selectPlace(try XCTUnwrap(session.searchResults.first))
        XCTAssertEqual(session.library.schoolPlace?.name, "学校")
        XCTAssertTrue(session.searchResults.isEmpty)
        XCTAssertNil(session.frequentAssignment)
    }

    func testChangingKeyReplansTransitWhileKeepingMapKitForWalking() async throws {
        let apple = MockMapProvider()
        let amap = MockMapProvider()
        apple.routeHandler = { mode in
            [PlannedRoute(id: "apple", name: mode.title, distanceMeters: 900, durationSeconds: 300,
                          coordinates: [], steps: [], mode: mode,
                          sourceLabel: mode == .transit ? "Apple 公交预计时间" : nil, isETAOnly: mode == .transit)]
        }
        let session = makeSession(provider: apple, transit: amap)
        session.transportMode = .transit
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.25, longitude: 120.16)))
        try await waitFor { !session.isPlanningRoute }
        XCTAssertTrue(session.selectedRoute?.isETAOnly == true)
        XCTAssertTrue(session.showsTransitAssistActions)
        session.startNavigation()
        XCTAssertEqual(session.panel, .directions)
        session.openAMapKeySettings()
        XCTAssertTrue(session.showProfileSheet)
        session.setAMapKey("  test-key  ")
        XCTAssertTrue(session.isPlanningRoute)
        XCTAssertTrue(session.routes.isEmpty)
        try await waitFor { !session.isPlanningRoute }
        XCTAssertEqual(session.settings.resolvedAMapKey, "test-key")
        XCTAssertEqual(session.settings.dataSource, .appleMapKit)
        XCTAssertEqual(amap.routeModes, [.transit])
        XCTAssertEqual(session.transitAssistMessage, "公交路线由高德提供")
        XCTAssertFalse(session.showsTransitAssistActions)
        session.setAMapKey("")
        try await waitFor { !session.isPlanningRoute }
        XCTAssertTrue(session.selectedRoute?.isETAOnly == true)
        session.transportMode = .walking
        try await waitFor { !session.isPlanningRoute }
        XCTAssertEqual(apple.routeModes, [.transit, .transit, .walking])
        XCTAssertNil(session.transitAssistMessage)
        XCTAssertFalse(session.showsTransitAssistActions)
    }

    func testFailedETAStillOffersTransitActionsAndEndCancelsPendingFix() async throws {
        let provider = MockMapProvider()
        provider.routeError = NSError(domain: MKErrorDomain, code: 5)
        let session = makeSession(provider: provider, withFix: false)
        session.transportMode = .transit
        session.startDirections(to: .fromCoordinate(hangzhou))
        XCTAssertTrue(session.showsTransitAssistActions)
        session.collapseHome()
        session.locationService.accept(Self.fix(hangzhou))
        await Task.yield()
        XCTAssertTrue(provider.routeModes.isEmpty)
        session.startDirections(to: .fromCoordinate(hangzhou))
        try await waitFor { !session.isPlanningRoute }
        XCTAssertTrue(session.showsTransitAssistActions)
        XCTAssertTrue(session.routeError?.contains("Apple 地图") == true)
        XCTAssertFalse(session.routeError?.contains("MKErrorDomain") == true)
        XCTAssertNil(session.bannerMessage)
    }

    func testPermissionLossCancelsPlanningAndGrantWaitsForANewFix() async throws {
        let provider = MockMapProvider()
        provider.holdRoute = true
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(hangzhou))
        try await waitFor { provider.pendingRoute != nil }
        session.locationService.authorization = .denied
        XCTAssertNil(session.locationService.coordinate)
        XCTAssertFalse(session.isPlanningRoute)
        XCTAssertTrue(session.routeError?.contains("允许") == true)
        provider.pendingRoute?.resume(throwing: MapDataError.noResults)
        try await waitFor { provider.heldRouteReturned }
        XCTAssertTrue(session.routeError?.contains("允许") == true)
        provider.holdRoute = false
        session.locationService.authorization = .authorizedWhenInUse
        XCTAssertEqual(provider.routeModes.count, 1)
        session.locationService.onFixFailure?()
        XCTAssertTrue(session.routeError?.contains("定位信号") == true)
        session.locationService.accept(Self.fix(hangzhou))
        try await waitFor { session.selectedRoute != nil }
        XCTAssertEqual(provider.routeModes.count, 2)
        XCTAssertNil(session.routeError)
    }

    func testActiveNavigationUpdatesGuidanceFromLocationFixes() async throws {
        let start = hangzhou
        let mid = CLLocationCoordinate2D(latitude: 30.2781, longitude: 120.1551)
        let end = CLLocationCoordinate2D(latitude: 30.2821, longitude: 120.1551)
        let provider = MockMapProvider()
        provider.routeHandler = { mode in
            [
                PlannedRoute(
                    id: "nav-live",
                    name: "导航",
                    distanceMeters: GeoPoint(start).distance(to: GeoPoint(end)),
                    durationSeconds: 240,
                    coordinates: [GeoPoint(start), GeoPoint(mid), GeoPoint(end)],
                    steps: [
                        RouteStep(id: "s0", instruction: "Start on Shixiang Road Side Road", distanceMeters: 0, point: GeoPoint(start), symbolName: "arrow.up"),
                        RouteStep(id: "s1", instruction: "右转", distanceMeters: 450, point: GeoPoint(mid), symbolName: "arrow.turn.up.right"),
                        RouteStep(id: "s2", instruction: "到达目的地", distanceMeters: 450, point: GeoPoint(end), symbolName: "flag.checkered")
                    ],
                    mode: mode
                )
            ]
        }
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(end, name: "终点"))
        try await waitFor { !session.isPlanningRoute && session.selectedRoute != nil }
        session.startNavigation()
        XCTAssertEqual(session.panel, .navigation)
        let initialRemaining = try XCTUnwrap(session.navigationProgress?.remainingDistanceMeters)
        XCTAssertGreaterThan(session.navigationProgress?.distanceToManeuverMeters ?? 0, 20)
        XCTAssertFalse(session.navigationProgress?.hasArrived ?? true)

        session.locationService.accept(Self.fix(mid))
        XCTAssertGreaterThanOrEqual(session.navigationStepIndex, 1)
        let midRemaining = try XCTUnwrap(session.navigationProgress?.remainingDistanceMeters)
        XCTAssertLessThan(midRemaining, initialRemaining)
        XCTAssertLessThan(session.navigationProgress?.remainingDurationSeconds ?? 240, 240)

        session.locationService.accept(Self.fix(end))
        XCTAssertEqual(session.navigationProgress?.hasArrived, true)
        XCTAssertEqual(session.navigationProgress?.remainingDistanceMeters, 0)
        XCTAssertEqual(session.currentNavigationStep?.instruction, "到达目的地")
    }

    func testSlowDirectionsWhileMovingDoNotLoopOrUndoRecenter() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        let end = GeoPoint(latitude: 30.30, longitude: 120.1551)
        let locations = [
            hangzhou,
            CLLocationCoordinate2D(latitude: 30.2751, longitude: 120.1551),
            CLLocationCoordinate2D(latitude: 30.2761, longitude: 120.1551)
        ]
        var calls = 0
        provider.routeHandler = { [weak session] mode in
            let origin = locations[min(calls, locations.count - 1)]
            calls += 1
            // Each delayed response arrives after another 100 m of travel.
            if calls < locations.count {
                session?.locationService.accept(Self.fix(locations[calls]))
            }
            return [PlannedRoute(id: "moving", name: "路线", distanceMeters: 2500, durationSeconds: 300,
                                 coordinates: [GeoPoint(origin), end], steps: [], mode: mode)]
        }
        session.startDirections(to: .fromCoordinate(end.coordinate))
        session.recenterOnUser()
        try await waitFor { !session.isPlanningRoute && session.selectedRoute != nil }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(session.selectedRoute?.coordinates.first, GeoPoint(locations[1]))
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
        session.locationService.accept(Self.fix(locations[2]))
        XCTAssertFalse(session.isPlanningRoute)
        session.locationService.accept(Self.fix(.init(latitude: 30.2771, longitude: 120.1551)))
        try await waitFor { !session.isPlanningRoute && calls >= 3 }
        XCTAssertEqual(calls, 3)
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
    }

    func testPanDuringFirstFixWaitSurvivesRouteResponse() async throws {
        let session = makeSession(provider: MockMapProvider(), withFix: false)
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.28, longitude: 120.16)))
        session.userDidPanMap()
        let position = session.cameraPosition
        session.locationService.accept(Self.fix(hangzhou))
        try await waitFor { session.selectedRoute != nil }
        XCTAssertEqual(session.cameraPosition, position)
    }

    func testReplanningSameTripPreservesSelectedRouteIndex() async throws {
        let provider = MockMapProvider()
        provider.routeHandler = { mode in
            [
                PlannedRoute(
                    id: "route-a",
                    name: "A",
                    distanceMeters: 900,
                    durationSeconds: 240,
                    coordinates: [GeoPoint(self.hangzhou), GeoPoint(.init(latitude: 30.28, longitude: 120.16))],
                    steps: [],
                    mode: mode
                ),
                PlannedRoute(
                    id: "route-b",
                    name: "B",
                    distanceMeters: 1_100,
                    durationSeconds: 280,
                    coordinates: [GeoPoint(self.hangzhou), GeoPoint(.init(latitude: 30.28, longitude: 120.16))],
                    steps: [],
                    mode: mode
                )
            ]
        }
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.28, longitude: 120.16), name: "终点"))
        try await waitFor { !session.isPlanningRoute && session.routes.count == 2 }
        session.selectRoute(1)
        XCTAssertEqual(session.selectedRouteIndex, 1)

        session.locationService.accept(
            CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 30.2755, longitude: 120.1551),
                altitude: 0,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                timestamp: Date()
            )
        )
        try await waitFor { !session.isPlanningRoute && session.routes.count == 2 }
        XCTAssertEqual(session.selectedRouteIndex, 1)
        XCTAssertEqual(session.selectedRoute?.id, "route-b")
    }

    func testLateFallbackFailureCannotFinishANewerRouteOrReopenClosedDirections() async throws {
        for close in [false, true] {
            let apple = MockMapProvider()
            let amap = MockMapProvider()
            let session = makeSession(provider: apple, transit: amap)
            session.setAMapKey("fixture")
            apple.routeError = MapDataError.noResults
            amap.holdRoute = true
            session.startDirections(to: .fromCoordinate(hangzhou))
            try await waitFor { amap.pendingRoute != nil }
            let fallback = try XCTUnwrap(amap.pendingRoute)
            if close {
                session.collapseHome()
            } else {
                apple.routeError = nil
                apple.holdRoute = true
                session.transportMode = .walking
                try await waitFor { apple.pendingRoute != nil }
            }
            fallback.resume(throwing: MapDataError.amap("过期错误"))
            try await waitFor { amap.heldRouteReturned }
            XCTAssertNil(session.routeError)
            XCTAssertEqual(session.panel, close ? .home : .directions)
            XCTAssertEqual(session.isPlanningRoute, !close)
            apple.pendingRoute?.resume(returning: [])
            session.collapseHome()
        }
    }

    func testFirstFixAndMovementDoNotReplayPausedSearchOrFallback() async throws {
        let apple = MockMapProvider()
        let amap = MockMapProvider()
        let session = makeSession(provider: apple, withFix: false, transit: amap)
        session.setAMapKey("fixture")
        apple.searchError = MapDataError.throttled
        session.submitSearch("公园")
        try await waitFor { !session.isSearching }
        session.locationService.accept(Self.fix(hangzhou))
        XCTAssertFalse(session.isSearching)
        XCTAssertNotNil(session.searchError)
        apple.searchError = nil
        session.retrySearch()
        try await waitFor { !session.isSearching }
        XCTAssertEqual(apple.searchQueries.count, 2)

        apple.routeError = MapDataError.noResults
        amap.routeError = MapDataError.amapRateLimited("余额耗尽")
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.28, longitude: 120.16)))
        try await waitFor { !session.isPlanningRoute }
        session.locationService.accept(Self.fix(.init(latitude: 30.276, longitude: 120.1551)))
        XCTAssertFalse(session.isPlanningRoute)
        XCTAssertEqual(session.routeError, "余额耗尽")
        amap.routeError = nil
        session.planRoutes()
        try await waitFor { session.selectedRoute != nil }
        XCTAssertEqual(amap.routeModes, [.driving, .driving])
    }

    func testOfflineMapKitFailureSkipsFallbackAndKeepsNetworkMessage() async throws {
        let apple = MockMapProvider()
        let amap = MockMapProvider()
        let session = makeSession(provider: apple, transit: amap)
        session.setAMapKey("fixture")
        apple.routeError = NSError(domain: MKErrorDomain, code: 5, userInfo: [
            NSUnderlyingErrorKey: URLError(.notConnectedToInternet)
        ])
        session.startDirections(to: .fromCoordinate(hangzhou))
        try await waitFor { !session.isPlanningRoute }
        XCTAssertTrue(amap.routeModes.isEmpty)
        XCTAssertTrue(session.routeError?.contains("网络") == true)
    }

    func testRouteErrorsReferToTheFailedServiceAndOperation() {
        func message(_ error: Error, _ source: MapDataSource, _ mode: TransportMode) -> String {
            MapSession.routeFailureMessage(error: error, origin: hangzhou, mode: mode,
                                           dataSource: source, hasAMapKey: false)
        }
        XCTAssertTrue(message(URLError(.timedOut), .appleMapKit, .transit).contains("网络"))
        XCTAssertTrue(message(MapDataError.missingAMapKey, .amap, .transit).contains("高德 Web 服务"))
        XCTAssertTrue(message(MapDataError.noResults, .amap, .walking).contains("高德未找到可用路线"))
        XCTAssertTrue(message(MapDataError.noResults, .appleMapKit, .driving).contains("Apple 地图未找到可用路线"))
    }

    func testChinaMapKitNetworkFailureDoesNotAskForAMapKey() {
        let hangzhou = CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551)
        let message = MapSession.routeFailureMessage(
            error: URLError(.notConnectedToInternet),
            origin: hangzhou,
            mode: .driving,
            dataSource: .appleMapKit,
            hasAMapKey: false
        )
        XCTAssertTrue(message.contains("网络"))
        XCTAssertFalse(message.contains("高德 Key"))
    }

    func testChinaDirectionsUnavailableAsksForAMapKeyOnlyWhenMissing() {
        let hangzhou = CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551)
        let unavailable = NSError(domain: "GEOErrorDomain", code: -7)
        let missingKey = MapSession.routeFailureMessage(
            error: unavailable,
            origin: hangzhou,
            mode: .driving,
            dataSource: .appleMapKit,
            hasAMapKey: false
        )
        XCTAssertTrue(missingKey.contains("填写高德 Key"))

        let configured = MapSession.routeFailureMessage(
            error: unavailable,
            origin: hangzhou,
            mode: .driving,
            dataSource: .appleMapKit,
            hasAMapKey: true,
            amapFallbackError: MapDataError.amap("高德路径规划失败")
        )
        XCTAssertEqual(configured, "高德路径规划失败")
        XCTAssertFalse(configured.contains("填写高德 Key"))
    }

    func testSheetFramingMovesLookAtSouthWhenSheetCoversBottom() {
        let session = makeSession(provider: MockMapProvider())
        session.mapSize = CGSize(width: 390, height: 844)
        session.mapTopInset = 120
        session.mapBottomInset = 420
        let user = CLLocationCoordinate2D(latitude: 31.230416, longitude: 121.473701)
        let framed = session.coordinateVisibleAboveSheet(user, heading: 0, distance: 900, pitch: 0)
        XCTAssertLessThan(framed.latitude, user.latitude)
        XCTAssertEqual(framed.longitude, user.longitude, accuracy: 0.0002)
    }
}
