import Foundation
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

/// Maps structured POI categories and Chinese / English names onto Apple Maps-style badges.
enum POIIconResolver {
    static func style(for place: Place) -> POIIconStyle {
        style(
            name: place.name,
            subtitle: [place.address, place.category].compactMap { $0 }.joined(separator: " "),
            category: place.category,
            categoryCode: place.categoryCode
        )
    }

    static func style(for suggestion: SearchSuggestion) -> POIIconStyle {
        style(
            name: suggestion.title,
            subtitle: suggestion.subtitle,
            category: suggestion.category,
            categoryCode: suggestion.categoryCode
        )
    }

    static func style(
        name: String,
        subtitle: String = "",
        category: String? = nil,
        categoryCode: String? = nil
    ) -> POIIconStyle {
        if let structured = structuredStyle(category: category, categoryCode: categoryCode) {
            return structured
        }
        // Prefer the place name so a hotel beside a metro station is not treated as transit.
        if let named = keywordStyle(name.lowercased()) {
            return named
        }
        let haystack = [name, subtitle, category ?? ""]
            .joined(separator: " ")
            .lowercased()
        return keywordStyle(haystack) ?? POIIconStyle(symbolName: "mappin", tint: .blue, kind: "place")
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
        let code = trimmed.lowercased()
        if code.hasPrefix("mkpoicategory") { return true }
        if isAMapTypePath(trimmed) { return true }
        return !amapTypecodes(in: trimmed).isEmpty
    }

    static func amapTypecodes(in raw: String) -> [String] {
        raw.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.range(of: #"^\d{6}$"#, options: .regularExpression) != nil }
    }

    static func isAMapTypePath(_ raw: String) -> Bool {
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3 else { return false }
        return parts.allSatisfy { !$0.isEmpty }
    }

    private static func structuredStyle(category: String?, categoryCode: String?) -> POIIconStyle? {
        let code = (categoryCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if isStructuredCategoryCode(code), let mapped = styleForCode(code) { return mapped }
        if let category {
            let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
            if isStructuredCategoryCode(trimmed), let mapped = styleForCode(trimmed) { return mapped }
            return keywordStyle(category.lowercased())
        }
        return nil
    }

    private static func styleForCode(_ raw: String) -> POIIconStyle? {
        let code = raw.lowercased()
        guard !code.isEmpty, isStructuredCategoryCode(code) else { return nil }

        if code.hasPrefix("mkpoicategory") {
            if code.contains("publictransport") { return subwayOrTransit(code) }
            if code.contains("airport") { return airport }
            if code.contains("restaurant") || code.contains("bakery") || code.contains("foodmarket") && code.contains("restaurant") {
                return restaurant
            }
            if code.contains("cafe") { return cafe }
            if code.contains("hotel") { return hotel }
            if code.contains("foodmarket") { return supermarket }
            if code.contains("store") { return mall }
            if code.contains("hospital") || code.contains("pharmacy") { return hospital }
            if code.contains("school") || code.contains("university") { return school }
            if code.contains("park") || code.contains("nationalpark") || code.contains("beach") { return park }
            if code.contains("museum") { return museum }
            if code.contains("parking") { return parking }
            if code.contains("gasstation") { return gas }
            if code.contains("evcharger") { return charging }
            if code.contains("bank") || code.contains("atm") { return bank }
        }

        for typecode in amapTypecodes(in: raw) {
            if let mapped = styleForAMapTypecode(typecode) { return mapped }
        }
        return nil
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
        if digits.hasPrefix("12") { return building }
        if digits.hasPrefix("09") { return hospital }
        if digits.hasPrefix("1412") || digits.hasPrefix("1413") { return school }
        if digits.hasPrefix("1101") || digits.hasPrefix("1102") { return park }
        if digits.hasPrefix("1401") || digits.hasPrefix("1402") { return museum }
        if digits.hasPrefix("1601") { return bank }
        return nil
    }

    private static func subwayOrTransit(_ code: String) -> POIIconStyle {
        if code.contains("airport") { return airport }
        return subway
    }

    private static func keywordStyle(_ text: String) -> POIIconStyle? {
        if matches(text, cafeKeywords) { return cafe }
        if matches(text, restaurantKeywords) { return restaurant }
        if matches(text, hospitalKeywords) { return hospital }
        if matches(text, schoolKeywords) { return school }
        if matches(text, hotelKeywords) { return hotel }
        if matches(text, supermarketKeywords) { return supermarket }
        if matches(text, subwayKeywords) || matchesSubwayExit(text) { return subway }
        if matches(text, railwayKeywords) { return railway }
        if matches(text, airportKeywords) { return airport }
        if matches(text, busKeywords) { return bus }
        if matches(text, parkingKeywords) { return parking }
        if matches(text, chargingKeywords) { return charging }
        if matches(text, gasKeywords) { return gas }
        if matches(text, bankKeywords) { return bank }
        if matches(text, museumKeywords) { return museum }
        if matches(text, parkKeywords) { return park }
        if matches(text, mallKeywords) { return mall }
        if matches(text, buildingKeywords) { return building }
        return nil
    }

    private static func matches(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { matchesKeyword(text, $0) }
    }

    /// English keywords use word boundaries so "tea" does not match "steak".
    /// Chinese keywords stay substring matches because they are not space-delimited.
    static func matchesKeyword(_ text: String, _ keyword: String) -> Bool {
        let haystack = text.lowercased()
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return false }
        if needle.unicodeScalars.allSatisfy(\.isASCII) {
            let pattern = "\\b\(NSRegularExpression.escapedPattern(for: needle))\\b"
            return haystack.range(of: pattern, options: .regularExpression) != nil
        }
        return haystack.contains(needle)
    }

    /// Subway exits only: Exit C2, A口, C2口, 地铁…出口. Bare "exit" / "出口" is not enough.
    /// Train, high-speed rail, gas, charging, and bus stations are never treated as subway exits.
    static func matchesSubwayExit(_ text: String) -> Bool {
        let haystack = text.lowercased()
        if isNonSubwayStationExit(text) { return false }
        if haystack.range(of: #"\bexit\s*[a-z]\d*\b"#, options: .regularExpression) != nil {
            return true
        }
        if haystack.range(of: #"\bexit\s*\d+\b"#, options: .regularExpression) != nil {
            return true
        }
        if text.range(of: #"[A-Za-z]\d*\s*口"#, options: .regularExpression) != nil {
            return true
        }
        if text.contains("号口") { return true }
        let mentionsExit = haystack.contains("出口") || matchesKeyword(haystack, "exit")
        let mentionsSubway = matches(haystack, subwayExitContextKeywords)
        return mentionsExit && mentionsSubway
    }

    /// Train / coach / fuel / airport exits share "Exit" with metro names, so exclude them
    /// unless the name is explicitly a subway / metro station.
    static func isNonSubwayStationExit(_ text: String) -> Bool {
        if mentionsExplicitSubway(text) { return false }
        if nonSubwayStationKeywords.contains(where: { text.contains($0) }) {
            return true
        }
        return matches(text.lowercased(), nonSubwayStationEnglishKeywords)
    }

    private static func mentionsExplicitSubway(_ text: String) -> Bool {
        let haystack = text.lowercased()
        return matches(haystack, subwayExitContextKeywords)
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

    private static let subwayKeywords = [
        "地铁", "轨道交通", "subway", "metro"
    ]
    private static let subwayExitContextKeywords = [
        "地铁", "地铁站", "轨道交通", "轻轨", "subway", "metro"
    ]
    private static let nonSubwayStationKeywords = [
        "火车站", "高铁站", "动车站", "加油站", "充电站", "汽车站", "客运站", "公交站"
    ]
    private static let nonSubwayStationEnglishKeywords = [
        "railway station", "train station", "bus station", "bus stop",
        "gas station", "petrol station", "charging station", "coach station",
        "ferry terminal", "airport"
    ]
    private static let railwayKeywords = [
        "火车站", "高铁站", "动车站", "高铁", "railway station", "railway",
        "train station", "hongqiao railway"
    ]
    private static let airportKeywords = ["机场", "airport"]
    private static let busKeywords = ["公交站", "公交车站", "bus stop", "bus station", "coach station"]
    private static let hospitalKeywords = ["医院", "诊所", "药店", "hospital", "clinic", "pharmacy"]
    private static let schoolKeywords = ["大学", "中学", "小学", "学校", "university", "school", "college"]
    private static let hotelKeywords = [
        "酒店", "宾馆", "民宿", "旅馆", "hotel", "inn", "resort",
        "全季", "如家", "汉庭", "亚朵", "美居", "希尔顿", "万豪", "凯悦", "香格里拉", "洲际",
        "mercure", "hilton", "marriott", "hyatt", "ibis", "sheraton", "westin", "atour", "holiday inn"
    ]
    private static let cafeKeywords = ["咖啡", "奶茶", "cafe", "coffee", "tea", "星巴克", "starbucks", "瑞幸", "luckin"]
    private static let restaurantKeywords = [
        "餐厅", "饭店", "美食", "烧烤", "火锅", "面馆", "小吃", "馄饨", "大包",
        "restaurant", "dining", "noodle"
    ]
    private static let supermarketKeywords = ["超市", "便利店", "菜场", "supermarket", "mart", "grocery"]
    private static let parkingKeywords = ["停车场", "停车", "parking"]
    private static let chargingKeywords = ["充电站", "充电桩", "charging station", "charging"]
    private static let gasKeywords = ["加油站", "gas station", "petrol station", "petrol"]
    private static let bankKeywords = ["银行", "bank", "atm"]
    private static let museumKeywords = ["博物馆", "教堂", "museum", "church"]
    private static let parkKeywords = ["公园", "景区", "park", "scenic"]
    private static let mallKeywords = ["商场", "购物中心", "购物", "mall", "shopping", "嘉里中心", "target", "walmart", "沃尔玛", "宜家", "ikea"]
    private static let buildingKeywords = [
        "大厦", "写字楼", "商务中心", "building", "tower", "plaza", "skyline"
    ]
}
