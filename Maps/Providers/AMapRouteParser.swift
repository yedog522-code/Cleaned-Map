import CoreLocation
import Foundation

/// Parses AMap Web Service JSON into app models.
/// AMap frequently returns `[]` instead of `""` or omitted keys for empty fields.
enum AMapRouteParser {
    /// Prefer AMap `typecode`; fall back to the official `type` path when the code is empty.
    static func structuredCategoryCode(typecode: Any?, type: Any?) -> String? {
        AMapJSON.string(typecode) ?? AMapJSON.string(type)
    }

    static func suggestions(fromTips tips: [[String: Any]]) -> [SearchSuggestion] {
        tips.enumerated().compactMap { index, tip in
            guard let name = AMapJSON.string(tip["name"]) else { return nil }
            let district = AMapJSON.string(tip["district"]) ?? ""
            let address = AMapJSON.string(tip["address"]) ?? ""
            let subtitle = [district, address].filter { !$0.isEmpty }.joined(separator: " · ")
            let point = AMapJSON.parseLonLat(AMapJSON.string(tip["location"])).map {
                GeoPoint(CoordinateTransform.gcj02ToWgs84($0))
            }
            let poiId = AMapJSON.string(tip["id"])
            return SearchSuggestion(
                id: poiId ?? "amap-tip-\(index)-\(name)",
                title: name,
                subtitle: subtitle,
                point: point,
                poiId: poiId,
                category: AMapJSON.string(tip["type"]),
                categoryCode: structuredCategoryCode(typecode: tip["typecode"], type: tip["type"])
            )
        }
    }

    static func places(from value: Any?) -> [Place] {
        AMapJSON.dictionaries(value).compactMap { poi in
            guard let name = AMapJSON.string(poi["name"]),
                  let gcj = AMapJSON.parseLonLat(AMapJSON.string(poi["location"])) else { return nil }
            let wgs = CoordinateTransform.gcj02ToWgs84(gcj)
            let business = AMapJSON.dictionary(poi["business"])
            let addressParts = [
                AMapJSON.string(poi["pname"]),
                AMapJSON.string(poi["cityname"]),
                AMapJSON.string(poi["adname"]),
                AMapJSON.string(poi["address"])
            ].compactMap { $0 }
            let address = addressParts.isEmpty ? AMapJSON.string(poi["address"]) : addressParts.joined()
            let id = AMapJSON.string(poi["id"]) ?? "\(name)-\(wgs.latitude)-\(wgs.longitude)"
            return Place(
                id: id,
                name: name,
                category: AMapJSON.string(poi["type"]),
                categoryCode: structuredCategoryCode(typecode: poi["typecode"], type: poi["type"]),
                address: address,
                point: GeoPoint(wgs),
                phone: AMapJSON.string(business?["tel"]) ?? AMapJSON.string(poi["tel"]),
                website: AMapJSON.string(business?["website"]),
                poiId: AMapJSON.string(poi["id"]),
                cityCode: AMapJSON.string(poi["citycode"]),
                adCode: AMapJSON.string(poi["adcode"]),
                cityName: AMapJSON.string(poi["cityname"])
            )
        }
    }

    static func pathRoutes(from json: [String: Any], mode: TransportMode, fallbackPrefix: String) -> [PlannedRoute] {
        let route = AMapJSON.dictionary(json["route"])
        let paths = AMapJSON.dictionaries(route?["paths"])
        return paths.enumerated().compactMap { index, path in
            pathRoute(path, index: index, mode: mode, fallbackName: "\(fallbackPrefix) \(index + 1)")
        }
    }

    static func transitRoutes(
        from json: [String: Any],
        originGCJ: CLLocationCoordinate2D,
        destinationGCJ: CLLocationCoordinate2D
    ) -> [PlannedRoute] {
        let route = AMapJSON.dictionary(json["route"])
        return AMapJSON.dictionaries(route?["transits"]).enumerated().compactMap { index, transit in
            transitRoute(transit, index: index, origin: originGCJ, destination: destinationGCJ)
        }
    }

    static func pathRoute(_ path: [String: Any], index: Int, mode: TransportMode, fallbackName: String) -> PlannedRoute? {
        let stepsJSON = AMapJSON.dictionaries(path["steps"])
        var coordinates: [GeoPoint] = []
        var steps: [RouteStep] = []
        var traffic: [TrafficSection] = []
        for (offset, step) in stepsJSON.enumerated() {
            if mode == .driving {
                for tmc in AMapJSON.dictionaries(step["tmcs"]) {
                    guard let raw = AMapJSON.string(tmc["tmc_status"] ?? tmc["status"]),
                          let status = TrafficSection.Status(rawValue: raw) else { continue }
                    let points = AMapJSON.parsePolyline(AMapJSON.string(tmc["tmc_polyline"] ?? tmc["polyline"]))
                        .map { GeoPoint(CoordinateTransform.gcj02ToWgs84($0)) }
                    guard points.count >= 2 else { continue }
                    if let last = traffic.last, last.status == status, last.coordinates.last == points.first {
                        traffic[traffic.count - 1].coordinates.append(contentsOf: points.dropFirst())
                    } else {
                        traffic.append(TrafficSection(id: traffic.count, status: status, coordinates: points))
                    }
                }
            }
            let polyline = AMapJSON.parsePolyline(AMapJSON.string(step["polyline"]))
                .map { GeoPoint(CoordinateTransform.gcj02ToWgs84($0)) }
            coordinates.append(contentsOf: polyline)
            let instruction = AMapJSON.string(step["instruction"])
                ?? AMapJSON.string(step["road_name"])
                ?? L10n.continueForward
            let distance = AMapJSON.double(step["step_distance"]) ?? AMapJSON.double(step["distance"]) ?? 0
            steps.append(
                RouteStep(
                    id: "amap-\(mode.rawValue)-\(index)-\(offset)",
                    instruction: instruction,
                    distanceMeters: distance,
                    point: polyline.last,
                    symbolName: symbol(for: instruction, mode: mode)
                )
            )
        }
        if coordinates.isEmpty {
            coordinates = AMapJSON.parsePolyline(AMapJSON.string(path["polyline"]))
                .map { GeoPoint(CoordinateTransform.gcj02ToWgs84($0)) }
        }
        guard coordinates.count >= 2 else { return nil }
        let cost = AMapJSON.dictionary(path["cost"])
        let duration = AMapJSON.double(cost?["duration"]) ?? AMapJSON.double(path["duration"]) ?? 0
        let distance = AMapJSON.double(path["distance"]) ?? 0
        let road = stepsJSON.compactMap { AMapJSON.string($0["road_name"]) }.first { !$0.isEmpty }
        return PlannedRoute(
            id: "amap-\(mode.rawValue)-\(index)-\(Int(distance))",
            name: road ?? fallbackName,
            distanceMeters: distance,
            durationSeconds: duration,
            coordinates: coordinates,
            steps: steps,
            mode: mode,
            source: .amap,
            usesGCJGeometry: false,
            trafficSections: traffic
        )
    }

    static func transitRoute(
        _ transit: [String: Any],
        index: Int,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) -> PlannedRoute? {
        let segmentsJSON = AMapJSON.dictionaries(transit["segments"])
        var coordinates: [GeoPoint] = []
        var steps: [RouteStep] = []
        var names: [String] = []
        var routeSegments: [RouteSegment] = []
        let reportedWalkingDistance = AMapJSON.double(transit["walking_distance"])
        var computedWalkingDistance = 0.0
        var rideCount = 0
        var segmentFare = 0.0

        for (offset, segment) in segmentsJSON.enumerated() {
            if let cost = AMapJSON.dictionary(segment["cost"]),
               let fee = AMapJSON.double(cost["transit_fee"]), fee > 0 {
                segmentFare += fee
            } else if let fee = AMapJSON.double(segment["cost"]), fee > 0 {
                segmentFare += fee
            }
            if let walking = AMapJSON.dictionary(segment["walking"]) {
                var walkPoints: [GeoPoint] = []
                for walk in AMapJSON.dictionaries(walking["steps"]) {
                    walkPoints.append(contentsOf: wgsPoints(from: walk["polyline"]))
                }
                if walkPoints.isEmpty {
                    walkPoints = wgsPoints(from: walking["polyline"])
                }
                coordinates.append(contentsOf: walkPoints)
                let distance = AMapJSON.double(walking["distance"]) ?? 0
                computedWalkingDistance += distance
                if distance > 0 || !walkPoints.isEmpty {
                    steps.append(
                        RouteStep(
                            id: "amap-transit-\(index)-walk-\(offset)",
                            instruction: L10n.walkingDistance(MapsFormatters.distance(distance)),
                            distanceMeters: distance,
                            // NavigationEngine treats the point as the end of this leg.
                            point: walkPoints.count >= 2 ? walkPoints.last : nil,
                            symbolName: "figure.walk"
                        )
                    )
                    if walkPoints.count >= 2 {
                        routeSegments.append(
                            RouteSegment(
                                id: "amap-transit-\(index)-walkseg-\(offset)",
                                kind: .walking,
                                coordinates: walkPoints,
                                lineName: nil
                            )
                        )
                    }
                }
            }

            appendTransitLines(
                from: segment["bus"],
                index: index,
                offset: offset,
                fallbackName: L10n.transit,
                symbolName: "bus.fill",
                coordinates: &coordinates,
                steps: &steps,
                names: &names,
                routeSegments: &routeSegments,
                rideCount: &rideCount
            )
            appendTransitLines(
                from: segment["railway"],
                index: index,
                offset: offset,
                fallbackName: L10n.subway,
                symbolName: "tram.fill",
                coordinates: &coordinates,
                steps: &steps,
                names: &names,
                routeSegments: &routeSegments,
                rideCount: &rideCount
            )
        }

        if coordinates.isEmpty {
            coordinates = wgsPoints(from: transit["polyline"])
        }
        // Don't turn an empty transit object into a successful straight-line route.
        guard !steps.isEmpty || coordinates.count >= 2 else { return nil }
        if coordinates.count < 2 {
            coordinates = [
                GeoPoint(CoordinateTransform.gcj02ToWgs84(origin)),
                GeoPoint(CoordinateTransform.gcj02ToWgs84(destination))
            ]
        }
        guard coordinates.count >= 2 else { return nil }
        let cost = AMapJSON.dictionary(transit["cost"])
        let fareValue = AMapJSON.double(cost?["transit_fee"])
            ?? AMapJSON.double(transit["cost"])
            ?? (segmentFare > 0 ? segmentFare : nil)
        let fareText: String?
        if let fareValue, fareValue > 0 {
            fareText = fareValue == fareValue.rounded()
                ? L10n.fareYuan(fareValue, fractionDigits: 0)
                : L10n.fareYuan(fareValue, fractionDigits: 1)
        } else {
            fareText = nil
        }
        let walkingDistance = reportedWalkingDistance ?? computedWalkingDistance
        return PlannedRoute(
            id: "amap-transit-\(index)",
            name: names.isEmpty ? L10n.transitRouteNumber(index + 1) : names.joined(separator: " → "),
            distanceMeters: AMapJSON.double(transit["distance"]) ?? 0,
            durationSeconds: AMapJSON.double(cost?["duration"]) ?? AMapJSON.double(transit["duration"]) ?? 0,
            coordinates: coordinates,
            steps: steps,
            mode: .transit,
            segments: routeSegments,
            fareText: fareText,
            walkingDistanceMeters: walkingDistance > 0 ? walkingDistance : nil,
            transferCount: max(rideCount - 1, 0),
            source: .amap,
            usesGCJGeometry: false
        )
    }

    private static func appendTransitLines(
        from value: Any?,
        index: Int,
        offset: Int,
        fallbackName: String,
        symbolName: String,
        coordinates: inout [GeoPoint],
        steps: inout [RouteStep],
        names: inout [String],
        routeSegments: inout [RouteSegment],
        rideCount: inout Int
    ) {
        guard let container = AMapJSON.dictionary(value) else { return }
        var lines = AMapJSON.dictionaries(container["buslines"])
        if lines.isEmpty {
            lines = AMapJSON.dictionaries(container["steps"])
        }
        if lines.isEmpty, AMapJSON.string(container["name"]) != nil || AMapJSON.string(container["trip"]) != nil {
            lines = [container]
        }
        guard let line = lines.first else { return }
        let name = AMapJSON.string(line["name"]) ?? AMapJSON.string(line["trip"]) ?? fallbackName
        names.append(name)
        rideCount += 1
        var linePoints = wgsPoints(from: line["polyline"])
        if linePoints.isEmpty {
            linePoints = stopPoints(from: line)
        }
        coordinates.append(contentsOf: linePoints)
        let departure = AMapJSON.string(AMapJSON.dictionary(line["departure_stop"])?["name"]) ?? ""
        let arrival = AMapJSON.string(AMapJSON.dictionary(line["arrival_stop"])?["name"]) ?? ""
        let viaCount = Int(AMapJSON.double(line["via_num"]) ?? 0)
        var via = [departure, arrival].filter { !$0.isEmpty }.joined(separator: " → ")
        if viaCount > 0 {
            via = via.isEmpty ? L10n.viaStops(viaCount) : L10n.viaAndStops(via, count: viaCount)
        }
        let isSubway = name.contains("地铁") || (AMapJSON.string(line["type"]) ?? "").contains("地铁")
        steps.append(
            RouteStep(
                id: "amap-transit-\(index)-ride-\(offset)-\(fallbackName)",
                instruction: via.isEmpty ? L10n.rideLine(name) : L10n.rideLineVia(name, via: via),
                distanceMeters: AMapJSON.double(line["distance"]) ?? 0,
                point: linePoints.count >= 2 ? linePoints.last : nil,
                symbolName: isSubway ? "tram.fill" : symbolName,
                lineName: name
            )
        )
        if linePoints.count >= 2 {
            routeSegments.append(
                RouteSegment(
                    id: "amap-transit-\(index)-rideseg-\(offset)-\(fallbackName)",
                    kind: .transit,
                    coordinates: linePoints,
                    lineName: name
                )
            )
        }
    }

    private static func wgsPoints(from value: Any?) -> [GeoPoint] {
        AMapJSON.parsePolyline(AMapJSON.string(value)).map { GeoPoint(CoordinateTransform.gcj02ToWgs84($0)) }
    }

    private static func stopPoints(from line: [String: Any]) -> [GeoPoint] {
        var stops: [CLLocationCoordinate2D] = []
        if let departure = AMapJSON.parseLonLat(AMapJSON.string(AMapJSON.dictionary(line["departure_stop"])?["location"])) {
            stops.append(departure)
        }
        for stop in AMapJSON.dictionaries(line["via_stops"]) {
            if let location = AMapJSON.parseLonLat(AMapJSON.string(stop["location"])) {
                stops.append(location)
            }
        }
        if let arrival = AMapJSON.parseLonLat(AMapJSON.string(AMapJSON.dictionary(line["arrival_stop"])?["location"])) {
            stops.append(arrival)
        }
        return stops.map { GeoPoint(CoordinateTransform.gcj02ToWgs84($0)) }
    }

    private static func symbol(for instruction: String, mode: TransportMode) -> String {
        if instruction.contains("左") { return "arrow.turn.up.left" }
        if instruction.contains("右") { return "arrow.turn.up.right" }
        if instruction.contains("到达") { return "flag.checkered" }
        if mode == .walking { return "figure.walk" }
        return "arrow.up"
    }
}
