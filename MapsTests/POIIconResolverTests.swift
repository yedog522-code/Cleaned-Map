import MapKit
import XCTest
@testable import Maps

final class POIIconResolverTests: XCTestCase {
    func testNilCategoryCodeReturnsDefaultPinRegardlessOfName() {
        XCTAssertEqual(POIIconResolver.style(for: Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "柏悦酒店")).symbolName, "mappin")
        XCTAssertEqual(POIIconResolver.style(for: Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "柏悦酒店")).kind, "place")
        XCTAssertEqual(POIIconResolver.style(for: Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.17), name: "凤起路地铁站")).kind, "place")
        XCTAssertEqual(POIIconResolver.style(for: Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.17), name: "Fengqi Road(Exit C2)")).kind, "place")
        XCTAssertEqual(POIIconResolver.style(for: Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "星巴克咖啡")).kind, "place")
        XCTAssertEqual(POIIconResolver.style(for: Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "全季酒店")).kind, "place")
        let suggestion = SearchSuggestion(id: "mk-complete-0", title: "柏悦酒店", subtitle: "杭州", point: nil, poiId: nil)
        XCTAssertEqual(POIIconResolver.style(for: suggestion).kind, "place")
    }

    func testMapKitHotelRestaurantCafeAndTransitCategories() {
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.hotel.rawValue).kind, "hotel")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.restaurant.rawValue).symbolName, "fork.knife")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.cafe.rawValue).symbolName, "cup.and.saucer.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.bakery.rawValue).kind, "restaurant")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.brewery.rawValue).kind, "restaurant")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.winery.rawValue).kind, "restaurant")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.foodMarket.rawValue).kind, "supermarket")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.store.rawValue).kind, "mall")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.publicTransport.rawValue).symbolName, "tram.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.airport.rawValue).symbolName, "airplane")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "MKPOICategoryHotel").kind, "hotel")
    }

    func testMapKitCivicOutdoorAndServiceCategories() {
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.hospital.rawValue).symbolName, "cross.case.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.pharmacy.rawValue).kind, "hospital")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.school.rawValue).symbolName, "graduationcap.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.university.rawValue).kind, "school")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.library.rawValue).kind, "library")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.park.rawValue).symbolName, "tree.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.nationalPark.rawValue).kind, "park")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.campground.rawValue).kind, "park")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.beach.rawValue).kind, "beach")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.museum.rawValue).kind, "museum")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.landmark.rawValue).kind, "museum")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.theater.rawValue).kind, "theater")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.movieTheater.rawValue).kind, "theater")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.stadium.rawValue).kind, "stadium")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.zoo.rawValue).kind, "zoo")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.aquarium.rawValue).kind, "aquarium")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.amusementPark.rawValue).kind, "amusement")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.bank.rawValue).symbolName, "banknote.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.atm.rawValue).kind, "bank")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.gasStation.rawValue).symbolName, "fuelpump.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.evCharger.rawValue).symbolName, "bolt.car.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.parking.rawValue).symbolName, "parkingsign")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.fitnessCenter.rawValue).kind, "fitness")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.nightlife.rawValue).kind, "nightlife")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.postOffice.rawValue).kind, "post")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.police.rawValue).kind, "police")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.fireStation.rawValue).kind, "fire")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.spa.rawValue).kind, "spa")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.laundry.rawValue).kind, "laundry")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.marina.rawValue).kind, "marina")
        XCTAssertEqual(POIIconResolver.style(categoryCode: MKPointOfInterestCategory.restroom.rawValue).kind, "restroom")
    }

    func testAMapTypecodesIncludingPipeDelimitedValues() {
        XCTAssertEqual(POIIconResolver.style(categoryCode: "150500").symbolName, "tram.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "150200").symbolName, "train.side.front.car")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "150700").symbolName, "bus.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "150100").symbolName, "airplane")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "150900").symbolName, "parkingsign")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "050500").symbolName, "cup.and.saucer.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "050100").symbolName, "fork.knife")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "060400").symbolName, "cart.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "060200").kind, "supermarket")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "060100").symbolName, "bag.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "100000").symbolName, "bed.double.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "090100").symbolName, "cross.case.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "141201").symbolName, "graduationcap.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "110101").symbolName, "tree.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "120201").symbolName, "building.2.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "120300").kind, "building")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "160100").symbolName, "banknote.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "010100").symbolName, "fuelpump.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "011100").symbolName, "bolt.car.fill")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "150500|150600").kind, "subway")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "999999|100000").kind, "hotel")
    }

    func testAMapTypePathsIncludingPipeDelimitedValues() {
        XCTAssertEqual(POIIconResolver.style(categoryCode: "交通设施服务;地铁站;地铁站").kind, "subway")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "交通设施服务;火车站;火车站").kind, "railway")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "交通设施服务;公交车站;公交车站相关").kind, "bus")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "餐饮服务;咖啡厅;咖啡厅").kind, "cafe")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "餐饮服务;中餐厅;中餐厅").kind, "restaurant")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "住宿服务;宾馆酒店;五星级宾馆").kind, "hotel")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "购物服务;超级市场;超市").kind, "supermarket")
        XCTAssertEqual(POIIconResolver.style(categoryCode: "风景名胜;公园广场;公园").kind, "park")
        XCTAssertEqual(
            POIIconResolver.style(categoryCode: "住宿服务;宾馆酒店;宾馆酒店|住宿服务;旅馆招待所;旅馆招待所").kind,
            "hotel"
        )
    }

    func testLegacyInferredCodesAndUnknownValuesFallBackToPin() {
        var guessed = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "星巴克咖啡")
        guessed.categoryCode = "cafe"
        XCTAssertEqual(POIIconResolver.style(for: guessed).kind, "place")
        var metro = Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.17), name: "龙翔桥")
        metro.categoryCode = "150500"
        XCTAssertEqual(POIIconResolver.style(for: metro).kind, "subway")
        XCTAssertTrue(POIIconResolver.isLegacyInferredCategoryCode("cafe"))
        XCTAssertFalse(POIIconResolver.isStructuredCategoryCode("subway"))
        XCTAssertTrue(POIIconResolver.isStructuredCategoryCode("MKPOICategoryHotel"))
        XCTAssertTrue(POIIconResolver.isStructuredCategoryCode("050500"))
        XCTAssertTrue(POIIconResolver.isStructuredCategoryCode("150500|150600"))
        XCTAssertTrue(POIIconResolver.isStructuredCategoryCode("餐饮服务;中餐厅;中餐厅"))
        XCTAssertFalse(POIIconResolver.isStructuredCategoryCode("1505"))
        XCTAssertFalse(POIIconResolver.isStructuredCategoryCode("cafe;hotel"))
        XCTAssertEqual(POIIconResolver.style(categoryCode: "not-a-code").kind, "place")
    }

    func testPlaceUsesStoredCategoryCodeOnly() {
        var place = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "出口")
        place.category = "地铁站"
        XCTAssertEqual(POIIconResolver.style(for: place).kind, "place")
        place.categoryCode = "150500"
        XCTAssertEqual(POIIconResolver.style(for: place).kind, "subway")
    }

    func testBestCategoryMatchRequiresNameAndNearbyDistance() {
        let saved = Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "柏悦酒店")
        var nearbyHotel = Place.fromCoordinate(.init(latitude: 30.2742, longitude: 120.1552), name: "柏悦酒店(西湖店)")
        nearbyHotel.categoryCode = "MKPOICategoryHotel"
        var nearbyCafe = Place.fromCoordinate(.init(latitude: 30.27415, longitude: 120.15515), name: "星巴克咖啡")
        nearbyCafe.categoryCode = "MKPOICategoryCafe"
        var farHotel = Place.fromCoordinate(.init(latitude: 30.2800, longitude: 120.1600), name: "柏悦酒店")
        farHotel.categoryCode = "MKPOICategoryHotel"

        XCTAssertEqual(
            POIIconResolver.bestCategoryMatch(for: saved, in: [nearbyCafe, nearbyHotel])?.categoryCode,
            "MKPOICategoryHotel"
        )
        XCTAssertNil(POIIconResolver.bestCategoryMatch(for: saved, in: [nearbyCafe]))
        XCTAssertNil(POIIconResolver.bestCategoryMatch(for: saved, in: [farHotel]))
        XCTAssertTrue(POIIconResolver.namesMatch("柏悦酒店", "柏悦酒店(西湖店)"))
        XCTAssertTrue(POIIconResolver.namesMatch(" 柏悦酒店 ", "柏悦酒店"))
        XCTAssertFalse(POIIconResolver.namesMatch("西湖", "西湖公园"))
        XCTAssertFalse(POIIconResolver.namesMatch("柏悦酒店", "星巴克咖啡"))
    }

    func testBestCategoryMatchWithoutCoordinateRequiresUnambiguousCluster() {
        var westLake = Place.fromCoordinate(.init(latitude: 30.2420, longitude: 120.1480), name: "西湖")
        westLake.categoryCode = "MKPOICategoryPark"
        var westLakePark = Place.fromCoordinate(.init(latitude: 30.2421, longitude: 120.1481), name: "西湖公园")
        westLakePark.categoryCode = "MKPOICategoryPark"
        var farBranch = Place.fromCoordinate(.init(latitude: 31.2304, longitude: 121.4737), name: "西湖")
        farBranch.categoryCode = "MKPOICategoryPark"

        XCTAssertEqual(
            POIIconResolver.bestCategoryMatch(forName: "西湖", near: nil, in: [westLake, westLakePark])?.name,
            "西湖"
        )
        XCTAssertNil(POIIconResolver.bestCategoryMatch(forName: "西湖", near: nil, in: [westLake, farBranch]))
    }

    func testCarryingSuggestionCategoryKeepsResolvedProviderCode() {
        var suggestion = SearchSuggestion(
            id: "mk-complete-0",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: nil,
            poiId: nil
        )
        suggestion.category = "酒店"
        suggestion.categoryCode = "MKPOICategoryHotel"
        let geocoded = Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "柏悦酒店")
        XCTAssertNil(geocoded.categoryCode)
        let carried = POIIconResolver.carryingSuggestionCategory(geocoded, from: suggestion)
        XCTAssertEqual(carried.categoryCode, "MKPOICategoryHotel")
        XCTAssertEqual(POIIconResolver.style(for: carried).kind, "hotel")
    }

    func testMatchingResolvedPlaceIgnoresDifferentlyNamedFirstResult() {
        let suggestion = SearchSuggestion(
            id: "mk-complete-0",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: nil,
            poiId: nil
        )
        var cafe = Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "星巴克咖啡")
        cafe.categoryCode = "MKPOICategoryCafe"
        var hotel = Place.fromCoordinate(.init(latitude: 30.2742, longitude: 120.1552), name: "柏悦酒店")
        hotel.categoryCode = "MKPOICategoryHotel"

        XCTAssertEqual(
            POIIconResolver.matchingResolvedPlace(for: suggestion, in: [cafe, hotel])?.categoryCode,
            "MKPOICategoryHotel"
        )
        XCTAssertNil(POIIconResolver.matchingResolvedPlace(for: suggestion, in: [cafe]))
        XCTAssertNil(POIIconResolver.placeWithoutBorrowedCategory(cafe).categoryCode)
    }

    func testMatchingResolvedPlaceStripsCategoryWhenSameNameResultsAreAmbiguous() {
        let suggestion = SearchSuggestion(
            id: "mk-complete-0",
            title: "西湖",
            subtitle: "杭州",
            point: nil,
            poiId: nil
        )
        var park = Place.fromCoordinate(.init(latitude: 30.2420, longitude: 120.1480), name: "西湖")
        park.category = "公园"
        park.categoryCode = "MKPOICategoryPark"
        var museum = Place.fromCoordinate(.init(latitude: 30.2421, longitude: 120.1481), name: "西湖")
        museum.category = "博物馆"
        museum.categoryCode = "MKPOICategoryMuseum"

        XCTAssertNil(POIIconResolver.bestCategoryMatch(forName: "西湖", near: nil, in: [park, museum]))
        let matched = POIIconResolver.matchingResolvedPlace(for: suggestion, in: [park, museum])
        XCTAssertEqual(matched?.name, "西湖")
        XCTAssertNil(matched?.category)
        XCTAssertNil(matched?.categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: matched!).kind, "place")
    }

    func testMatchingResolvedPlaceStripsCategoryWhenNearestSameNameResultIsFartherThan150m() {
        let suggestion = SearchSuggestion(
            id: "mk-complete-1",
            title: "柏悦酒店",
            subtitle: "杭州",
            point: GeoPoint(.init(latitude: 30.2741, longitude: 120.1551)),
            poiId: nil
        )
        var farHotel = Place.fromCoordinate(.init(latitude: 31.2304, longitude: 121.4737), name: "柏悦酒店")
        farHotel.category = "酒店"
        farHotel.categoryCode = "MKPOICategoryHotel"

        XCTAssertNil(
            POIIconResolver.bestCategoryMatch(
                forName: "柏悦酒店",
                near: suggestion.point,
                in: [farHotel]
            )
        )
        let matched = POIIconResolver.matchingResolvedPlace(for: suggestion, in: [farHotel])
        XCTAssertEqual(matched?.name, "柏悦酒店")
        XCTAssertNil(matched?.category)
        XCTAssertNil(matched?.categoryCode)
    }

    func testMatchingResolvedPlaceKeepsSuggestionCategoryAfterAmbiguousFallback() throws {
        var suggestion = SearchSuggestion(
            id: "mk-complete-2",
            title: "西湖",
            subtitle: "杭州",
            point: nil,
            poiId: nil
        )
        suggestion.category = "公园"
        suggestion.categoryCode = "MKPOICategoryPark"
        var park = Place.fromCoordinate(.init(latitude: 30.2420, longitude: 120.1480), name: "西湖")
        park.categoryCode = "MKPOICategoryPark"
        var museum = Place.fromCoordinate(.init(latitude: 30.2421, longitude: 120.1481), name: "西湖")
        museum.categoryCode = "MKPOICategoryMuseum"

        let matched = try XCTUnwrap(POIIconResolver.matchingResolvedPlace(for: suggestion, in: [park, museum]))
        XCTAssertNil(matched.categoryCode)
        let resolved = POIIconResolver.carryingSuggestionCategory(matched, from: suggestion)
        XCTAssertEqual(resolved.categoryCode, "MKPOICategoryPark")
        XCTAssertEqual(resolved.category, "公园")
        XCTAssertEqual(POIIconResolver.style(for: resolved).kind, "park")
    }
}
