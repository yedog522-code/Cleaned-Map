import CoreLocation
import XCTest
@testable import Maps

final class AMapRouteParserTests: XCTestCase {
    func testTMCTrafficSectionsAlignWithDrivingLineAndSkipUnknownOrBrokenGeometry() throws {
        let path: [String: Any] = ["steps": [[
            "polyline": "120.15,30.27;120.16,30.28;120.17,30.29",
            "tmcs": [
                ["tmc_status": "畅通", "tmc_polyline": "120.15,30.27,120.16,30.28"],
                ["tmc_status": "拥堵", "tmc_polyline": "120.16,30.28;120.17,30.29"],
                ["tmc_status": "未知", "tmc_polyline": "120.16,30.28;120.17,30.29"],
                ["tmc_status": "缓行", "tmc_polyline": "bad"]
            ]
        ]]]
        let route = try XCTUnwrap(AMapRouteParser.pathRoute(path, index: 0, mode: .driving, fallbackName: "A"))
        XCTAssertEqual(route.source, .amap)
        XCTAssertEqual(route.usesGCJGeometry, false)
        XCTAssertEqual(route.trafficSections.map(\.status), [.clear, .congested])
        XCTAssertEqual(route.trafficSections.first?.coordinates.first, route.coordinates.first)
        XCTAssertEqual(route.trafficSections.last?.coordinates.last, route.coordinates.last)
        let engine = NavigationEngine(route: route)
        let start = route.coordinates[1], end = route.coordinates[2]
        let midway = GeoPoint(latitude: (start.latitude + end.latitude) / 2,
                              longitude: (start.longitude + end.longitude) / 2)
        let remaining = engine.remainingTraffic(on: [midway, end])
        XCTAssertEqual(remaining.map(\.status), [.congested])
        XCTAssertEqual(remaining.first?.coordinates, [midway, end])
        let walk = try XCTUnwrap(AMapRouteParser.pathRoute(path, index: 0, mode: .walking, fallbackName: "B"))
        XCTAssertTrue(walk.trafficSections.isEmpty)
    }

    func testDrivingParserReadsStepsAndConvertsCoordinates() {
        let json: [String: Any] = [
            "route": [
                "paths": [
                    [
                        "distance": "1200",
                        "duration": [] as [Any],
                        "cost": ["duration": "360"],
                        "steps": [
                            [
                                "instruction": "向左前方行驶",
                                "road_name": "延安路",
                                "step_distance": "400",
                                "polyline": "120.155100,30.274100;120.156000,30.275000"
                            ],
                            [
                                "instruction": "到达目的地",
                                "road_name": [] as [Any],
                                "step_distance": "800",
                                "polyline": "120.156000,30.275000;120.158000,30.276500"
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let routes = AMapRouteParser.pathRoutes(from: json, mode: .driving, fallbackPrefix: "驾车路线")
        XCTAssertEqual(routes.count, 1)
        XCTAssertEqual(routes[0].name, "延安路")
        XCTAssertEqual(routes[0].distanceMeters, 1200)
        XCTAssertEqual(routes[0].durationSeconds, 360)
        XCTAssertGreaterThanOrEqual(routes[0].coordinates.count, 2)
        XCTAssertEqual(routes[0].steps.count, 2)
        let firstStepEnd = CoordinateTransform.gcj02ToWgs84(
            CLLocationCoordinate2D(latitude: 30.275000, longitude: 120.156000)
        )
        XCTAssertEqual(routes[0].steps[0].point?.latitude ?? 0, firstStepEnd.latitude, accuracy: 0.000001)
        XCTAssertEqual(routes[0].steps[0].point?.longitude ?? 0, firstStepEnd.longitude, accuracy: 0.000001)

        let first = routes[0].coordinates[0].coordinate
        let gcj = CLLocationCoordinate2D(latitude: 30.274100, longitude: 120.155100)
        let expected = CoordinateTransform.gcj02ToWgs84(gcj)
        XCTAssertEqual(first.latitude, expected.latitude, accuracy: 0.000001)
        XCTAssertEqual(first.longitude, expected.longitude, accuracy: 0.000001)
    }

    func testWalkingParserFallsBackToPathPolylineWhenStepsAreEmpty() {
        let json: [String: Any] = [
            "route": [
                "paths": [
                    [
                        "distance": "500",
                        "duration": "420",
                        "polyline": "120.150000,30.270000;120.151000,30.271000",
                        "steps": [] as [Any]
                    ]
                ]
            ]
        ]
        let routes = AMapRouteParser.pathRoutes(from: json, mode: .walking, fallbackPrefix: "步行路线")
        XCTAssertEqual(routes.count, 1)
        XCTAssertEqual(routes[0].coordinates.count, 2)
        XCTAssertEqual(routes[0].mode, .walking)
    }

    func testTransitParserHandlesV5CostDictAndEmptyWalkingFields() {
        let json: [String: Any] = [
            "route": [
                "transits": [
                    [
                        "distance": "6400",
                        "walking_distance": "380",
                        "cost": [
                            "duration": "1500",
                            "transit_fee": "4.0"
                        ],
                        "segments": [
                            [
                                "walking": [
                                    "distance": "180",
                                    "steps": [
                                        [
                                            "polyline": "120.160000,30.250000;120.161000,30.251000"
                                        ]
                                    ]
                                ],
                                "bus": [
                                    "buslines": [
                                        [
                                            "name": "地铁1号线(湘湖--萧山国际机场)",
                                            "type": "地铁线路",
                                            "distance": "5200",
                                            "via_num": "6",
                                            "polyline": "120.161000,30.251000;120.180000,30.260000",
                                            "departure_stop": ["name": "龙翔桥", "location": [] as [Any]],
                                            "arrival_stop": ["name": "火车东站", "location": "120.180000,30.260000"]
                                        ]
                                    ]
                                ],
                                "railway": [] as [Any]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let origin = CLLocationCoordinate2D(latitude: 30.250000, longitude: 120.160000)
        let destination = CLLocationCoordinate2D(latitude: 30.260000, longitude: 120.180000)
        let routes = AMapRouteParser.transitRoutes(from: json, originGCJ: origin, destinationGCJ: destination)
        XCTAssertEqual(routes.count, 1)
        XCTAssertEqual(routes[0].durationSeconds, 1500)
        XCTAssertEqual(routes[0].fareText, "票价 4 元")
        XCTAssertEqual(routes[0].walkingDistanceMeters, 380)
        XCTAssertEqual(routes[0].transferCount, 0)
        XCTAssertTrue(routes[0].name.contains("地铁1号线"))
        XCTAssertFalse(routes[0].segments.isEmpty)
        XCTAssertTrue(routes[0].steps.contains(where: { $0.lineName?.contains("地铁1号线") == true }))
    }

    func testTransitGuidanceKeepsEachWalkAndRideUntilItsEnd() throws {
        let walk = ["distance": "222", "polyline": "120.16,30.25;120.16,30.252"]
        let ride = ["name": "1路", "distance": "888", "polyline": "120.16,30.252;120.16,30.260"]
        let transfer = ["distance": "222", "polyline": "120.16,30.260;120.16,30.262"]
        let segments: [[String: Any]] = [
            ["walking": walk, "bus": ["buslines": [ride]]],
            ["walking": transfer]
        ]
        let route = try XCTUnwrap(AMapRouteParser.transitRoute(
            ["segments": segments], index: 0,
            origin: .init(latitude: 30.25, longitude: 120.16),
            destination: .init(latitude: 30.262, longitude: 120.16)
        ))
        let engine = NavigationEngine(route: route)
        XCTAssertEqual(route.segments.count, 3)
        var previous = 0
        for (index, segment) in route.segments.enumerated() {
            let start = try XCTUnwrap(segment.coordinates.first)
            let progress = engine.progress(from: start.coordinate, previousStepIndex: previous)
            XCTAssertEqual(progress.stepIndex, index)
            XCTAssertEqual(progress.distanceToManeuverMeters, route.steps[index].distanceMeters, accuracy: 5)
            XCTAssertFalse(progress.hasArrived)
            previous = progress.stepIndex
        }
        let end = try XCTUnwrap(route.coordinates.last)
        XCTAssertTrue(engine.progress(from: end.coordinate, previousStepIndex: previous).hasArrived)
    }

    func testTransitParserHandlesV3StringCostAndMissingSegments() {
        let json: [String: Any] = [
            "route": [
                "transits": [
                    [
                        "distance": "2100",
                        "duration": "900",
                        "cost": "2.0",
                        "walking_distance": [] as [Any],
                        "polyline": "120.170000,30.240000;120.175000,30.245000",
                        "segments": [] as [Any]
                    ]
                ]
            ]
        ]
        let origin = CLLocationCoordinate2D(latitude: 30.240000, longitude: 120.170000)
        let destination = CLLocationCoordinate2D(latitude: 30.245000, longitude: 120.175000)
        let routes = AMapRouteParser.transitRoutes(from: json, originGCJ: origin, destinationGCJ: destination)
        XCTAssertEqual(routes.count, 1)
        XCTAssertEqual(routes[0].fareText, "票价 2 元")
        XCTAssertEqual(routes[0].coordinates.count, 2)
    }

    func testInvalidDistanceDurationAndStopCountDoNotTrap() throws {
        let path: [String: Any] = [
            "distance": "NaN", "duration": "1e100", "polyline": "120.15,30.25;120.16,30.26"
        ]
        let route = try XCTUnwrap(AMapRouteParser.pathRoute(path, index: 0, mode: .walking, fallbackName: "步行"))
        XCTAssertEqual(route.distanceMeters, 0)
        XCTAssertEqual(route.durationSeconds, 0)
        let bus = ["name": "1路", "via_num": "infinity", "polyline": "120.15,30.25;120.16,30.26"]
        let transit = try XCTUnwrap(AMapRouteParser.transitRoute(
            ["segments": [["bus": ["buslines": [bus]]]]], index: 0,
            origin: .init(latitude: 30.25, longitude: 120.15),
            destination: .init(latitude: 30.26, longitude: 120.16)
        ))
        XCTAssertEqual(transit.steps.first?.instruction, "乘坐 1路")
    }

    func testEmptyRouteObjectDoesNotThrow() {
        let json: [String: Any] = ["route": [] as [Any]]
        XCTAssertTrue(AMapRouteParser.pathRoutes(from: json, mode: .driving, fallbackPrefix: "驾车路线").isEmpty)
        XCTAssertTrue(
            AMapRouteParser.transitRoutes(
                from: json,
                originGCJ: CLLocationCoordinate2D(latitude: 30, longitude: 120),
                destinationGCJ: CLLocationCoordinate2D(latitude: 30.1, longitude: 120.1)
            ).isEmpty
        )
    }

    func testTransitWithOnlyEmptyArraysDoesNotCreateARoute() {
        let empty = [Any]()
        let json: [String: Any] = [
            "route": ["transits": [["segments": empty, "cost": empty, "polyline": empty]]]
        ]
        let routes = AMapRouteParser.transitRoutes(
            from: json,
            originGCJ: .init(latitude: 30.25, longitude: 120.16),
            destinationGCJ: .init(latitude: 30.26, longitude: 120.18)
        )
        XCTAssertTrue(routes.isEmpty)
    }

    @MainActor
    func testMapKitTransitWithKeyFallsBackFromEmptyV5ToV3() async throws {
        let suite = "maps.transit.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, keychainAccount: nil)
        settings.setAMapKey("fixture")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TransitFixtureProtocol.self]
        let http = URLSession(configuration: config)
        defer { http.invalidateAndCancel() }
        let location = LocationService(manager: nil)
        location.accept(CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551),
            altitude: 0,
            horizontalAccuracy: 8,
            verticalAccuracy: 8,
            timestamp: Date()
        ))
        let session = MapSession(
            library: LibraryStore(defaults: defaults),
            settings: settings,
            locationService: location,
            amapTransitProvider: AMapWebProvider(settings: settings, session: http)
        )
        session.transportMode = .transit
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.25, longitude: 120.16)))
        for _ in 0..<150 where session.isPlanningRoute {
            try await Task.sleep(for: .milliseconds(10))
        }
        let route = try XCTUnwrap(session.selectedRoute, session.routeError ?? "Missing route")
        XCTAssertEqual(route.name, "地铁1号线")
        XCTAssertEqual(route.durationSeconds, 720)
        XCTAssertEqual(route.sourceLabel, "公交路线由高德提供")
        XCTAssertEqual(route.segments.first?.kind, .transit)
        XCTAssertFalse(route.isETAOnly)
        XCTAssertFalse(session.showsTransitAssistActions)
        XCTAssertEqual(settings.dataSource, .appleMapKit)
    }

    func testPOIParserConvertsGCJLocationAndIgnoresEmptyAddressArray() {
        let pois: [[String: Any]] = [
            [
                "id": "B0001",
                "name": "西湖",
                "location": "120.148000,30.242000",
                "address": [] as [Any],
                "cityname": "杭州市",
                "pname": "浙江省",
                "adname": "西湖区",
                "type": "风景名胜",
                "citycode": "0571",
                "adcode": "330106"
            ]
        ]
        let places = AMapRouteParser.places(from: pois)
        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places[0].name, "西湖")
        XCTAssertEqual(places[0].cityCode, "0571")
        let gcj = CLLocationCoordinate2D(latitude: 30.242000, longitude: 120.148000)
        let wgs = CoordinateTransform.gcj02ToWgs84(gcj)
        XCTAssertEqual(places[0].coordinate.latitude, wgs.latitude, accuracy: 0.000001)
        XCTAssertEqual(places[0].coordinate.longitude, wgs.longitude, accuracy: 0.000001)
    }

    @MainActor
    func testTransitRateLimitDoesNotTriggerV3Fallback() async throws {
        let limits = ["HTTP_429", "QPS_HAS_EXCEEDED_THE_LIMIT", "CQPS_HAS_EXCEEDED_THE_LIMIT"]
        try await withLimitedProvider(limits) { provider, _ in
            let origin = CLLocationCoordinate2D(latitude: 30.25, longitude: 120.16)
            let destination = Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.18))
            do {
                _ = try await provider.routes(from: origin, to: destination, mode: .transit)
                XCTFail("The v5 rate limit should end this request")
            } catch {
                XCTAssertTrue(MapDataError.shouldPauseLookups(error))
                let message = MapSession.routeFailureMessage(
                    error: error, origin: origin, mode: .transit, dataSource: .appleMapKit, hasAMapKey: true
                )
                XCTAssertTrue(message.contains("过于频繁"), message)
            }
        }
    }

    @MainActor
    func testExhaustedBalanceStopsTransitFallbackAndAutomaticPinBackfill() async throws {
        try await withLimitedProvider(["HTTP_403_QUOTA", "ABROAD_QUOTA_PLAN_RUN_OUT"]) { provider, _ in
            let origin = CLLocationCoordinate2D(latitude: 30.25, longitude: 120.16)
            let destination = Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.18))
            do {
                _ = try await provider.routes(from: origin, to: destination, mode: .transit)
                XCTFail("An exhausted balance must stop transit fallback")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("余额"))
            }
            let pin = try await provider.resolve(
                .init(id: "station", title: "车站", subtitle: "杭州", point: destination.point, poiId: "B0001"),
                near: nil
            )
            XCTAssertNil(pin.cityCode)
            do {
                _ = try await provider.lookupStructuredCategory(for: pin)
                XCTFail("Automatic category lookup should be paused")
            } catch {
                XCTAssertTrue(MapDataError.shouldPauseLookups(error))
            }
            // Explicit requests are still allowed.
            let address = try await provider.reverseGeocode(origin)
            XCTAssertEqual(address.cityCode, "0571")
        }
    }

    @MainActor
    func testThrottledInputTipsSkipTheNextFragmentButAllowExplicitSearch() async throws {
        try await withLimitedProvider(["HTTP_429", "DAILY_QUERY_OVER_LIMIT"]) { provider, _ in
            for fragment in ["西", "西湖"] {
                do {
                    _ = try await provider.autocomplete(query: fragment, near: nil)
                    XCTFail("A throttled input-tips request must pause subsequent fragments")
                } catch {
                    XCTAssertTrue(MapDataError.shouldPauseLookups(error))
                }
            }
            let results = try await provider.search(query: "西湖", near: nil, region: nil)
            XCTAssertEqual(results.first?.name, "西湖")
        }
    }

    @MainActor
    func testLimitedPlaceDetailKeepsTheKnownPinWithoutCallingReverseGeocode() async throws {
        let limits = ["ACCESS_TOO_FREQUENT", "CKQPS_HAS_EXCEEDED_THE_LIMIT", "CUQPS_HAS_EXCEEDED_THE_LIMIT"]
        try await withLimitedProvider(limits) { provider, _ in
            let point = GeoPoint(latitude: 30.25, longitude: 120.16)
            let suggestion = SearchSuggestion(
                id: "station", title: "车站", subtitle: "杭州", point: point,
                poiId: "B0001", categoryCode: "150500"
            )
            let resolved = try await provider.resolve(suggestion, near: nil)
            XCTAssertEqual(resolved.point, point)
            XCTAssertEqual(resolved.address, suggestion.subtitle)
            XCTAssertEqual(resolved.categoryCode, suggestion.categoryCode)
            XCTAssertNil(resolved.cityCode, "An extra reverse-geocode request would have filled cityCode")
        }
    }

    @MainActor
    func testAMapLimitsStopSavedPlaceRequestsButAllowALaterRetry() async throws {
        let limits = ["DAILY_QUERY_OVER_LIMIT", "USER_DAILY_QUERY_OVER_LIMIT", "ABROAD_DAILY_QUERY_OVER_LIMIT"]
        try await withLimitedProvider(limits) { provider, library in
            library.addRecent(.fromCoordinate(.init(latitude: 30.25, longitude: 120.16), name: "甲"))
            library.addRecent(.fromCoordinate(.init(latitude: 30.26, longitude: 120.18), name: "乙"))
            let first = try XCTUnwrap(library.recents.first)
            for _ in 0..<2 {
                var ids: [String] = []
                await library.backfillMissingCategories { place in
                    ids.append(place.id)
                    return try await provider.lookupStructuredCategory(for: place)
                }
                XCTAssertEqual(ids, [first.id])
            }
        }
    }

    @MainActor
    private func withLimitedProvider(
        _ limits: [String], _ test: (AMapWebProvider, LibraryStore) async throws -> Void
    ) async throws {
        for info in limits {
            let suite = "maps.amap.limits.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = SettingsStore(defaults: defaults, keychainAccount: nil)
            settings.setAMapKey("fixture")
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [LimitedFixtureProtocol.self]
            config.httpAdditionalHeaders = ["X-Fixture-Info": info]
            let http = URLSession(configuration: config)
            defer { http.invalidateAndCancel() }
            try await test(AMapWebProvider(settings: settings, session: http), LibraryStore(defaults: defaults))
        }
    }

    func testPOIParserFallsBackToTypeWhenTypecodeIsEmpty() {
        let pois: [[String: Any]] = [
            [
                "id": "B0002",
                "name": "柏悦酒店",
                "location": "120.148000,30.242000",
                "type": "住宿服务;宾馆酒店;五星级宾馆",
                "typecode": [] as [Any]
            ]
        ]
        let places = AMapRouteParser.places(from: pois)
        XCTAssertEqual(places.first?.categoryCode, "住宿服务;宾馆酒店;五星级宾馆")
        XCTAssertEqual(POIIconResolver.style(for: places[0]).kind, "hotel")
    }

    func testInputTipsPreserveTypecodeAndFallBackToType() {
        let tips: [[String: Any]] = [
            [
                "id": "B0003",
                "name": "凤起路地铁站",
                "district": "杭州市",
                "address": "凤起路",
                "location": "120.160000,30.260000",
                "type": "交通设施服务;地铁站;地铁站",
                "typecode": "150500"
            ],
            [
                "id": "B0004",
                "name": "柏悦酒店",
                "district": "杭州市",
                "address": [] as [Any],
                "type": "住宿服务;宾馆酒店;五星级宾馆",
                "typecode": [] as [Any]
            ]
        ]
        let suggestions = AMapRouteParser.suggestions(fromTips: tips)
        XCTAssertEqual(suggestions.count, 2)
        XCTAssertEqual(suggestions[0].categoryCode, "150500")
        XCTAssertEqual(POIIconResolver.style(for: suggestions[0]).kind, "subway")
        XCTAssertEqual(suggestions[1].categoryCode, "住宿服务;宾馆酒店;五星级宾馆")
        XCTAssertEqual(POIIconResolver.style(for: suggestions[1]).kind, "hotel")
    }

    @MainActor
    func testResolveByPoiIdCarriesSuggestionCategoryWhenDetailHasNone() async throws {
        let suite = "maps.amap.resolve.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, keychainAccount: nil)
        settings.setAMapKey("fixture")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlaceDetailFixtureProtocol.self]
        let http = URLSession(configuration: config)
        defer { http.invalidateAndCancel() }
        let provider = AMapWebProvider(settings: settings, session: http)

        var suggestion = SearchSuggestion(
            id: "amap-B0005",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: nil,
            poiId: "B0005"
        )
        suggestion.category = "住宿服务;宾馆酒店;五星级宾馆"
        suggestion.categoryCode = "100101"

        let resolved = try await provider.resolve(suggestion, near: nil)
        XCTAssertEqual(resolved.name, "柏悦酒店")
        XCTAssertEqual(resolved.poiId, "B0005")
        XCTAssertEqual(resolved.categoryCode, "100101")
        XCTAssertEqual(POIIconResolver.style(for: resolved).kind, "hotel")
    }

    @MainActor
    func testResolveByPoiIdKeepsDetailCategoryWhenPresent() async throws {
        let suite = "maps.amap.resolve.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, keychainAccount: nil)
        settings.setAMapKey("fixture")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlaceDetailWithCategoryFixtureProtocol.self]
        let http = URLSession(configuration: config)
        defer { http.invalidateAndCancel() }
        let provider = AMapWebProvider(settings: settings, session: http)

        var suggestion = SearchSuggestion(
            id: "amap-B0006",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: nil,
            poiId: "B0006"
        )
        suggestion.category = "公园"
        suggestion.categoryCode = "110101"

        let resolved = try await provider.resolve(suggestion, near: nil)
        XCTAssertEqual(resolved.categoryCode, "100101")
        XCTAssertEqual(POIIconResolver.style(for: resolved).kind, "hotel")
    }
}

private final class LimitedFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "restapi.amap.com" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let status: Int
        let json: String
        switch url.path {
        case "/v3/geocode/regeo":
            status = 200
            json = #"{"status":"1","regeocode":{"addressComponent":{"citycode":"0571"}}}"#
        case "/v5/place/text":
            status = 200
            json = #"{"status":"1","pois":[{"id":"B0001","name":"西湖","location":"120.148000,30.242000"}]}"#
        case "/v3/assistant/inputtips":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(query?.first { $0.name == "keywords" }?.value, "西")
            fallthrough
        case "/v5/direction/transit/integrated", "/v5/place/detail", "/v5/place/around":
            guard let info = request.value(forHTTPHeaderField: "X-Fixture-Info") else {
                XCTFail("Missing limit fixture")
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            if info == "HTTP_403_QUOTA" || info == "ABROAD_QUOTA_PLAN_RUN_OUT" {
                XCTAssertNotEqual(url.path, "/v5/place/around")
            }
            if info == "HTTP_403_QUOTA" {
                status = 403
                json = #"{"status":"0","info":"余额耗尽","infocode":40000}"#
            } else {
                status = info == "HTTP_429" ? 429 : 200
                json = status == 429 ? "{}" : #"{"status":"0","info":"\#(info)"}"#
            }
        default:
            XCTFail("Unexpected follow-up call to \(url.path)")
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class TransitFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "restapi.amap.com",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json: String
        switch url.path {
        case "/v3/geocode/regeo":
            json = #"{"status":"1","regeocode":{"pois":[],"addressComponent":{"citycode":"0571","city":[],"adcode":[]}}}"#
        case "/v5/direction/transit/integrated":
            json = #"{"status":"1","route":{"transits":[{"segments":[],"polyline":[]}]}}"#
        case "/v3/direction/transit/integrated":
            json = """
            {"status":"1","route":{"transits":[{"duration":"720","cost":[],"distance":"2600","segments":[
              {"walking":[],"railway":[],"bus":{"buslines":[{"name":"地铁1号线","via_num":[],
              "polyline":"120.16,30.27;120.17,30.25","arrival_stop":[]}]}}
            ]}]}}
            """
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class PlaceDetailFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "restapi.amap.com",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard url.path == "/v5/place/detail" else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let json = #"{"status":"1","pois":[{"id":"B0005","name":"柏悦酒店","location":"120.148000,30.242000","type":[],"typecode":[]}]}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class PlaceDetailWithCategoryFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "restapi.amap.com",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard url.path == "/v5/place/detail" else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let json = #"{"status":"1","pois":[{"id":"B0006","name":"柏悦酒店","location":"120.148000,30.242000","type":"住宿服务;宾馆酒店;五星级宾馆","typecode":"100101"}]}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
