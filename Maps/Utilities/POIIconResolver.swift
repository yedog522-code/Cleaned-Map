import Foundation
import MapKit
import SwiftUI

enum POIBadgeTint: String, Equatable {
    case blue
    case cyan
    case teal
    case sky
    case orange
    case brown
    case purple
    case amber
    case yellow
    case indigo
    case red
    case green
    case pink

    var color: Color {
        switch self {
        case .blue: return MapsTheme.blue
        case .cyan: return Color(red: 0.20, green: 0.68, blue: 0.90)
        case .teal: return Color(red: 0.18, green: 0.62, blue: 0.62)
        case .sky: return Color(red: 0.35, green: 0.68, blue: 0.98)
        case .orange: return Color(red: 0.96, green: 0.55, blue: 0.16)
        case .brown: return Color(red: 0.62, green: 0.42, blue: 0.24)
        case .purple: return Color(red: 0.56, green: 0.35, blue: 0.86)
        case .amber: return Color(red: 0.93, green: 0.68, blue: 0.13)
        case .yellow: return Color(red: 0.90, green: 0.72, blue: 0.16)
        case .indigo: return Color(red: 0.35, green: 0.40, blue: 0.72)
        case .red: return Color(red: 0.90, green: 0.27, blue: 0.27)
        case .green: return Color(red: 0.30, green: 0.68, blue: 0.38)
        case .pink: return Color(red: 0.86, green: 0.40, blue: 0.58)
        }
    }
}

struct POIIconStyle: Equatable {
    var symbolName: String
    var tint: POIBadgeTint
    var kind: String

    var color: Color { tint.color }
}

/// Maps Apple MapKit and AMap structured POI categories onto Apple Maps-style badges.
/// Place names and subtitles are never inspected.
enum POIIconResolver {
    static let defaultStyle = POIIconStyle(symbolName: "mappin", tint: .blue, kind: "place")

    static func style(for place: Place) -> POIIconStyle {
        style(categoryCode: place.categoryCode)
    }

    static func style(for suggestion: SearchSuggestion) -> POIIconStyle {
        style(categoryCode: suggestion.categoryCode)
    }

    static func style(categoryCode: String?) -> POIIconStyle {
        styleForCode(categoryCode) ?? defaultStyle
    }

    /// Inferred `POIIconStyle.kind` values written by intermediate builds into `categoryCode`.
    static let legacyInferredCategoryCodes: Set<String> = [
        "subway", "railway", "bus", "airport", "restaurant", "cafe", "hotel",
        "supermarket", "mall", "building", "hospital", "school", "park",
        "museum", "parking", "gas", "charging", "bank", "place"
    ]

    /// Guessed icon kinds are not structured MapKit / AMap categories.
    static func isLegacyInferredCategoryCode(_ raw: String?) -> Bool {
        let code = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return legacyInferredCategoryCodes.contains(code)
    }

    /// Genuine structured codes: MapKit `MKPOICategory*`, 6-digit AMap typecodes
    /// (`150500` or `150500|150600`), or AMap `大类;中类;小类` type paths.
    static func isStructuredCategoryCode(_ raw: String?) -> Bool {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isLegacyInferredCategoryCode(trimmed) else { return false }
        if trimmed.lowercased().hasPrefix("mkpoicategory") { return true }
        if isAMapTypePath(trimmed) { return true }
        return !amapTypecodes(in: trimmed).isEmpty
    }

    static func amapTypecodes(in raw: String) -> [String] {
        raw.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.range(of: #"^\d{6}$"#, options: .regularExpression) != nil }
    }

    static func isAMapTypePath(_ raw: String) -> Bool {
        let paths = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard !paths.isEmpty else { return false }
        return paths.allSatisfy { path in
            let parts = path.split(separator: ";", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return parts.count == 3 && parts.allSatisfy { !$0.isEmpty }
        }
    }

    static let categoryMatchMaxDistance: CLLocationDistance = 150

    static func normalizedPlaceName(_ name: String) -> String {
        var text = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parenthetical = [#"\([^)]*\)"#, #"（[^）]*）"#, #"\[[^\]]*\]"#]
        for pattern in parenthetical {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let removable = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
        return String(text.unicodeScalars.filter { !removable.contains($0) })
    }

    /// Name match used only to confirm a provider result is the same saved place.
    /// This is not used to guess a POI type from the name.
    static func namesMatch(_ lhs: String, _ rhs: String) -> Bool {
        let a = normalizedPlaceName(lhs)
        let b = normalizedPlaceName(rhs)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b
    }

    static func bestCategoryMatch(
        for place: Place,
        in results: [Place],
        maxDistance: CLLocationDistance = categoryMatchMaxDistance
    ) -> Place? {
        bestCategoryMatch(forName: place.name, near: place.point, in: results, maxDistance: maxDistance)
    }

    static func bestCategoryMatch(
        forName name: String,
        near point: GeoPoint?,
        in results: [Place],
        maxDistance: CLLocationDistance = categoryMatchMaxDistance
    ) -> Place? {
        let named = results.filter {
            isStructuredCategoryCode($0.categoryCode) && namesMatch($0.name, name)
        }
        guard !named.isEmpty else { return nil }
        if let point {
            guard let match = named.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) }) else {
                return nil
            }
            return match.point.distance(to: point) <= maxDistance ? match : nil
        }
        // Without a coordinate, only accept an unambiguous same-name cluster.
        let codes = Set(named.compactMap(\.categoryCode))
        guard codes.count == 1, let first = named.first else { return nil }
        let clustered = named.allSatisfy { $0.point.distance(to: first.point) <= maxDistance }
        return clustered ? first : nil
    }

    /// Picks a search result for a suggestion only when the normalized name matches.
    /// A differently named first result must not contribute its category.
    /// When `bestCategoryMatch` rejects a same-name result for ambiguity or distance,
    /// the fallback may still return that place, but its category is stripped so it
    /// cannot bypass the consistency and 150 m checks. A later
    /// `carryingSuggestionCategory` call can restore the suggestion's own category.
    static func matchingResolvedPlace(for suggestion: SearchSuggestion, in results: [Place]) -> Place? {
        if let match = bestCategoryMatch(forName: suggestion.title, near: suggestion.point, in: results) {
            return match
        }
        guard let fallback = results.first(where: { namesMatch($0.name, suggestion.title) }) else {
            return nil
        }
        return placeWithoutBorrowedCategory(fallback)
    }

    static func placeWithoutBorrowedCategory(_ place: Place) -> Place {
        var cleaned = place
        cleaned.category = nil
        cleaned.categoryCode = nil
        return cleaned
    }

    static func carryingSuggestionCategory(_ place: Place, from suggestion: SearchSuggestion) -> Place {
        var resolved = place
        if resolved.categoryCode == nil || !isStructuredCategoryCode(resolved.categoryCode) {
            if isStructuredCategoryCode(suggestion.categoryCode) {
                resolved.category = suggestion.category ?? resolved.category
                resolved.categoryCode = suggestion.categoryCode
            }
        }
        return resolved
    }

    private static func styleForCode(_ raw: String?) -> POIIconStyle? {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard isStructuredCategoryCode(trimmed) else { return nil }

        if trimmed.lowercased().hasPrefix("mkpoicategory") {
            return mapKitStyles[trimmed] ?? mapKitStyles[canonicalMapKitRawValue(trimmed)]
        }

        for typecode in amapTypecodes(in: trimmed) {
            if let mapped = styleForAMapTypecode(typecode) { return mapped }
        }

        if isAMapTypePath(trimmed) {
            return styleForAMapTypePath(trimmed)
        }
        return nil
    }

    private static func canonicalMapKitRawValue(_ raw: String) -> String {
        mapKitStyles.keys.first { $0.caseInsensitiveCompare(raw) == .orderedSame } ?? raw
    }

    private static func styleForAMapTypecode(_ digits: String) -> POIIconStyle? {
        if digits.hasPrefix("1505") { return subway }
        if digits.hasPrefix("1502") { return railway }
        if digits.hasPrefix("1504") || digits.hasPrefix("1507") { return bus }
        if digits.hasPrefix("1501") { return airport }
        if digits.hasPrefix("1509") { return parking }
        if digits.hasPrefix("0111") { return charging }
        if digits.hasPrefix("0101") { return gas }
        if digits.hasPrefix("0505") { return cafe }
        if digits.hasPrefix("05") { return restaurant }
        if digits.hasPrefix("100") || digits.hasPrefix("10") { return hotel }
        if digits.hasPrefix("0602") || digits.hasPrefix("0604") { return supermarket }
        if digits.hasPrefix("0601") || digits.hasPrefix("06") { return mall }
        if digits.hasPrefix("1202") || digits.hasPrefix("1203") { return building }
        if digits.hasPrefix("09") { return hospital }
        if digits.hasPrefix("1412") || digits.hasPrefix("1413") { return school }
        if digits.hasPrefix("11") { return park }
        if digits.hasPrefix("1401") || digits.hasPrefix("1402") { return museum }
        if digits.hasPrefix("1601") { return bank }
        return nil
    }

    /// Official AMap `type` paths (`大类;中类;小类`), including `|`-delimited alternatives.
    private static func styleForAMapTypePath(_ raw: String) -> POIIconStyle? {
        for path in raw.split(separator: "|") {
            let parts = path.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 3 else { continue }
            let major = parts[0]
            let mid = parts[1]
            let minor = parts[2]
            let joined = parts.joined(separator: ";")

            if joined.contains("地铁") || mid.contains("地铁") || minor.contains("地铁") { return subway }
            if joined.contains("火车") || joined.contains("高铁") || joined.contains("动车") { return railway }
            if joined.contains("公交") || joined.contains("长途汽车") || joined.contains("客运") { return bus }
            if joined.contains("机场") { return airport }
            if joined.contains("停车") { return parking }
            if joined.contains("充电") { return charging }
            if joined.contains("加油") { return gas }
            if mid.contains("咖啡") || mid.contains("茶艺") || minor.contains("咖啡") || minor.contains("茶艺") {
                return cafe
            }
            if major.contains("餐饮") { return restaurant }
            if mid.contains("超级市场") || mid.contains("便利店") || minor.contains("超级市场") || minor.contains("便利店") {
                return supermarket
            }
            if major.contains("购物") { return mall }
            if major.contains("住宿") { return hotel }
            if major.contains("医疗") { return hospital }
            if mid.contains("学校") || mid.contains("高等院校") || minor.contains("学校") || joined.contains("大学") {
                return school
            }
            if major.contains("风景名胜") || major.contains("公园") { return park }
            if mid.contains("博物馆") || minor.contains("博物馆") { return museum }
            if major.contains("金融") || mid.contains("银行") || mid.contains("ATM") { return bank }
            if mid.contains("楼宇") || mid.contains("商务写字楼") || joined.contains("产业园区") { return building }
        }
        return nil
    }

    private static let subway = POIIconStyle(symbolName: "tram.fill", tint: .cyan, kind: "subway")
    private static let railway = POIIconStyle(symbolName: "train.side.front.car", tint: .blue, kind: "railway")
    private static let bus = POIIconStyle(symbolName: "bus.fill", tint: .teal, kind: "bus")
    private static let airport = POIIconStyle(symbolName: "airplane", tint: .sky, kind: "airport")
    private static let restaurant = POIIconStyle(symbolName: "fork.knife", tint: .orange, kind: "restaurant")
    private static let cafe = POIIconStyle(symbolName: "cup.and.saucer.fill", tint: .brown, kind: "cafe")
    private static let hotel = POIIconStyle(symbolName: "bed.double.fill", tint: .purple, kind: "hotel")
    private static let supermarket = POIIconStyle(symbolName: "cart.fill", tint: .amber, kind: "supermarket")
    private static let mall = POIIconStyle(symbolName: "bag.fill", tint: .yellow, kind: "mall")
    private static let building = POIIconStyle(symbolName: "building.2.fill", tint: .indigo, kind: "building")
    private static let hospital = POIIconStyle(symbolName: "cross.case.fill", tint: .red, kind: "hospital")
    private static let school = POIIconStyle(symbolName: "graduationcap.fill", tint: .brown, kind: "school")
    private static let park = POIIconStyle(symbolName: "tree.fill", tint: .green, kind: "park")
    private static let museum = POIIconStyle(symbolName: "building.columns.fill", tint: .pink, kind: "museum")
    private static let parking = POIIconStyle(symbolName: "parkingsign", tint: .blue, kind: "parking")
    private static let gas = POIIconStyle(symbolName: "fuelpump.fill", tint: .orange, kind: "gas")
    private static let charging = POIIconStyle(symbolName: "bolt.car.fill", tint: .green, kind: "charging")
    private static let bank = POIIconStyle(symbolName: "banknote.fill", tint: .green, kind: "bank")
    private static let nightlife = POIIconStyle(symbolName: "wineglass.fill", tint: .purple, kind: "nightlife")
    private static let theater = POIIconStyle(symbolName: "theatermasks.fill", tint: .pink, kind: "theater")
    private static let stadium = POIIconStyle(symbolName: "sportscourt.fill", tint: .green, kind: "stadium")
    private static let fitness = POIIconStyle(symbolName: "figure.run", tint: .orange, kind: "fitness")
    private static let zoo = POIIconStyle(symbolName: "pawprint.fill", tint: .brown, kind: "zoo")
    private static let aquarium = POIIconStyle(symbolName: "fish.fill", tint: .cyan, kind: "aquarium")
    private static let amusement = POIIconStyle(symbolName: "sparkles", tint: .yellow, kind: "amusement")
    private static let post = POIIconStyle(symbolName: "envelope.fill", tint: .blue, kind: "post")
    private static let police = POIIconStyle(symbolName: "shield.fill", tint: .indigo, kind: "police")
    private static let fire = POIIconStyle(symbolName: "flame.fill", tint: .red, kind: "fire")
    private static let spa = POIIconStyle(symbolName: "sparkles", tint: .pink, kind: "spa")
    private static let laundry = POIIconStyle(symbolName: "washer.fill", tint: .teal, kind: "laundry")
    private static let marina = POIIconStyle(symbolName: "sailboat.fill", tint: .sky, kind: "marina")
    private static let restroom = POIIconStyle(symbolName: "toilet.fill", tint: .blue, kind: "restroom")
    private static let car = POIIconStyle(symbolName: "car.fill", tint: .indigo, kind: "car")
    private static let library = POIIconStyle(symbolName: "books.vertical.fill", tint: .brown, kind: "library")
    private static let beach = POIIconStyle(symbolName: "beach.umbrella.fill", tint: .yellow, kind: "beach")

    /// Official `MKPointOfInterestCategory` raw values, including later SDK additions.
    private static let mapKitStyles: [String: POIIconStyle] = [
        MKPointOfInterestCategory.airport.rawValue: airport,
        "MKPOICategoryAirportTerminal": airport,
        MKPointOfInterestCategory.amusementPark.rawValue: amusement,
        MKPointOfInterestCategory.aquarium.rawValue: aquarium,
        MKPointOfInterestCategory.atm.rawValue: bank,
        MKPointOfInterestCategory.bakery.rawValue: restaurant,
        MKPointOfInterestCategory.bank.rawValue: bank,
        MKPointOfInterestCategory.beach.rawValue: beach,
        MKPointOfInterestCategory.brewery.rawValue: restaurant,
        MKPointOfInterestCategory.cafe.rawValue: cafe,
        MKPointOfInterestCategory.campground.rawValue: park,
        MKPointOfInterestCategory.carRental.rawValue: car,
        MKPointOfInterestCategory.evCharger.rawValue: charging,
        MKPointOfInterestCategory.fireStation.rawValue: fire,
        MKPointOfInterestCategory.fitnessCenter.rawValue: fitness,
        MKPointOfInterestCategory.foodMarket.rawValue: supermarket,
        MKPointOfInterestCategory.gasStation.rawValue: gas,
        MKPointOfInterestCategory.hospital.rawValue: hospital,
        MKPointOfInterestCategory.hotel.rawValue: hotel,
        MKPointOfInterestCategory.laundry.rawValue: laundry,
        MKPointOfInterestCategory.library.rawValue: library,
        MKPointOfInterestCategory.marina.rawValue: marina,
        MKPointOfInterestCategory.movieTheater.rawValue: theater,
        MKPointOfInterestCategory.museum.rawValue: museum,
        MKPointOfInterestCategory.nationalPark.rawValue: park,
        MKPointOfInterestCategory.nightlife.rawValue: nightlife,
        MKPointOfInterestCategory.park.rawValue: park,
        MKPointOfInterestCategory.parking.rawValue: parking,
        MKPointOfInterestCategory.pharmacy.rawValue: hospital,
        MKPointOfInterestCategory.police.rawValue: police,
        MKPointOfInterestCategory.postOffice.rawValue: post,
        MKPointOfInterestCategory.publicTransport.rawValue: subway,
        MKPointOfInterestCategory.restaurant.rawValue: restaurant,
        MKPointOfInterestCategory.restroom.rawValue: restroom,
        MKPointOfInterestCategory.school.rawValue: school,
        MKPointOfInterestCategory.stadium.rawValue: stadium,
        MKPointOfInterestCategory.store.rawValue: mall,
        MKPointOfInterestCategory.theater.rawValue: theater,
        MKPointOfInterestCategory.university.rawValue: school,
        MKPointOfInterestCategory.winery.rawValue: restaurant,
        MKPointOfInterestCategory.zoo.rawValue: zoo,
        MKPointOfInterestCategory.animalService.rawValue: zoo,
        MKPointOfInterestCategory.automotiveRepair.rawValue: car,
        MKPointOfInterestCategory.baseball.rawValue: stadium,
        MKPointOfInterestCategory.basketball.rawValue: stadium,
        MKPointOfInterestCategory.beauty.rawValue: spa,
        MKPointOfInterestCategory.bowling.rawValue: stadium,
        MKPointOfInterestCategory.castle.rawValue: museum,
        MKPointOfInterestCategory.conventionCenter.rawValue: building,
        MKPointOfInterestCategory.distillery.rawValue: restaurant,
        MKPointOfInterestCategory.fairground.rawValue: amusement,
        MKPointOfInterestCategory.fishing.rawValue: park,
        MKPointOfInterestCategory.fortress.rawValue: museum,
        MKPointOfInterestCategory.golf.rawValue: stadium,
        MKPointOfInterestCategory.goKart.rawValue: stadium,
        MKPointOfInterestCategory.hiking.rawValue: park,
        MKPointOfInterestCategory.kayaking.rawValue: marina,
        MKPointOfInterestCategory.landmark.rawValue: museum,
        MKPointOfInterestCategory.mailbox.rawValue: post,
        MKPointOfInterestCategory.miniGolf.rawValue: stadium,
        MKPointOfInterestCategory.musicVenue.rawValue: theater,
        MKPointOfInterestCategory.nationalMonument.rawValue: museum,
        MKPointOfInterestCategory.planetarium.rawValue: museum,
        MKPointOfInterestCategory.rockClimbing.rawValue: park,
        MKPointOfInterestCategory.rvPark.rawValue: park,
        MKPointOfInterestCategory.skatePark.rawValue: stadium,
        MKPointOfInterestCategory.skating.rawValue: stadium,
        MKPointOfInterestCategory.skiing.rawValue: stadium,
        MKPointOfInterestCategory.soccer.rawValue: stadium,
        MKPointOfInterestCategory.spa.rawValue: spa,
        MKPointOfInterestCategory.surfing.rawValue: beach,
        MKPointOfInterestCategory.swimming.rawValue: stadium,
        MKPointOfInterestCategory.tennis.rawValue: stadium,
        MKPointOfInterestCategory.volleyball.rawValue: stadium,
        "MKPOICategoryAutomotiveDealership": car,
        "MKPOICategoryCommercialVehicleDealership": car,
        "MKPOICategoryMotorbikeDealership": car,
        "MKPOICategoryInformationBooth": museum,
        "MKPOICategoryPicnicArea": park,
        "MKPOICategoryRangerStation": park,
        "MKPOICategoryRestArea": parking,
        "MKPOICategoryScenicView": park,
        "MKPOICategoryTicketOffice": theater,
        "MKPOICategoryVisitorCenter": museum
    ]
}
