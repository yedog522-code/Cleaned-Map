import XCTest
@testable import Maps

final class POIIconResolverTests: XCTestCase {
    func testFengqiRoadExitUsesSubwayIcon() {
        let style = POIIconResolver.style(name: "Fengqi Road(Exit C2)", subtitle: "Hangzhou")
        XCTAssertEqual(style.symbolName, "tram.fill")
        XCTAssertEqual(style.kind, "subway")
    }

    func testChineseSubwayStationUsesSubwayIcon() {
        let style = POIIconResolver.style(name: "凤起路地铁站", subtitle: "地铁1号线")
        XCTAssertEqual(style.symbolName, "tram.fill")
        XCTAssertEqual(style.kind, "subway")
    }

    func testHangzhouPlazaSkylineBuildingUsesBuildingIcon() {
        let style = POIIconResolver.style(name: "Hangzhou Plaza Skyline Building No.1", subtitle: "钱江新城")
        XCTAssertEqual(style.symbolName, "building.2.fill")
        XCTAssertEqual(style.kind, "building")
    }

    func testRestaurantHotelAndSupermarketKeywords() {
        XCTAssertEqual(POIIconResolver.style(name: "外婆家餐厅").symbolName, "fork.knife")
        XCTAssertEqual(POIIconResolver.style(name: "海底捞火锅").symbolName, "fork.knife")
        XCTAssertEqual(POIIconResolver.style(name: "全季酒店").symbolName, "bed.double.fill")
        XCTAssertEqual(POIIconResolver.style(name: "如家宾馆").kind, "hotel")
        XCTAssertEqual(POIIconResolver.style(name: "盒马超市").symbolName, "cart.fill")
        XCTAssertEqual(POIIconResolver.style(name: "FamilyMart便利店").kind, "supermarket")
    }

    func testHotelWinsOverAmbiguousFanDianWhenHotelWordsPresent() {
        XCTAssertEqual(POIIconResolver.style(name: "杭州大厦宾馆").kind, "hotel")
        XCTAssertEqual(POIIconResolver.style(name: "知味观饭店").kind, "restaurant")
    }

    func testHospitalSchoolParkAndTransitCodes() {
        XCTAssertEqual(POIIconResolver.style(name: "浙一医院").symbolName, "cross.case.fill")
        XCTAssertEqual(POIIconResolver.style(name: "浙江大学").symbolName, "graduationcap.fill")
        XCTAssertEqual(POIIconResolver.style(name: "西湖公园").symbolName, "tree.fill")
        XCTAssertEqual(
            POIIconResolver.style(name: "龙翔桥", category: "地铁站", categoryCode: "150500").symbolName,
            "tram.fill"
        )
        XCTAssertEqual(
            POIIconResolver.style(name: "Station", categoryCode: "MKPOICategoryPublicTransport").kind,
            "subway"
        )
    }

    func testCafeMallAirportAndFallback() {
        XCTAssertEqual(POIIconResolver.style(name: "星巴克咖啡").symbolName, "cup.and.saucer.fill")
        XCTAssertEqual(POIIconResolver.style(name: "湖滨银泰商场").symbolName, "bag.fill")
        XCTAssertEqual(POIIconResolver.style(name: "萧山机场").symbolName, "airplane")
        XCTAssertEqual(POIIconResolver.style(name: "无名地点").symbolName, "mappin")
    }

    func testPlaceUsesStoredCategoryCode() {
        var place = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "出口")
        place.category = "地铁站"
        place.categoryCode = "150500"
        XCTAssertEqual(POIIconResolver.style(for: place).kind, "subway")
    }

    func testBrandNamesAndHotelNearMetroUsePlaceName() {
        XCTAssertEqual(POIIconResolver.style(name: "星巴克(杭州东站店)").kind, "cafe")
        XCTAssertEqual(POIIconResolver.style(name: "星巴克(景芳地铁站商业街店)").kind, "cafe")
        XCTAssertEqual(POIIconResolver.style(name: "星巴克(浙江省人民医院店)").kind, "cafe")
        XCTAssertEqual(POIIconResolver.style(name: "Mercure Hangzhou West Lake").kind, "hotel")
        XCTAssertEqual(POIIconResolver.style(name: "Target", subtitle: "Stevens Creek Blvd").kind, "mall")
        XCTAssertEqual(
            POIIconResolver.style(
                name: "Atour Hotel Hangzhou West Lake Hubin Fengqi Road Metro Station",
                subtitle: "Yuewang Rd, Hangzhou"
            ).kind,
            "hotel"
        )
        XCTAssertEqual(POIIconResolver.style(name: "Fengqi Road(Exit C2)", subtitle: "Hangzhou").kind, "subway")
    }

    func testEnglishKeywordsUseWordBoundaries() {
        XCTAssertNotEqual(POIIconResolver.style(name: "Steak House").kind, "cafe")
        XCTAssertEqual(POIIconResolver.style(name: "Steak House").kind, "place")
        XCTAssertNotEqual(POIIconResolver.style(name: "Bangkok Grill").kind, "bank")
        XCTAssertEqual(POIIconResolver.style(name: "Bangkok Grill").kind, "place")
        XCTAssertEqual(POIIconResolver.style(name: "Fengqi Road(Exit C2)", subtitle: "Hangzhou").kind, "subway")
        XCTAssertEqual(POIIconResolver.style(name: "凤起路站A口").kind, "subway")
        XCTAssertNotEqual(POIIconResolver.style(name: "Emergency Exit Lounge").kind, "subway")
        XCTAssertNotEqual(POIIconResolver.style(name: "市民中心").kind, "building")
    }

    func testTrainGasAndBusStationExitsAreNotClassifiedAsSubway() {
        XCTAssertNotEqual(POIIconResolver.style(name: "杭州东站出口").kind, "subway")
        XCTAssertNotEqual(POIIconResolver.style(name: "加油站出口").kind, "subway")
        XCTAssertEqual(POIIconResolver.style(name: "加油站出口").kind, "gas")
        XCTAssertNotEqual(POIIconResolver.style(name: "汽车站出口").kind, "subway")
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("杭州东站出口"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("加油站出口"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("汽车站出口"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("高铁站出口"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("充电站出口"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("客运站出口"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("公交站出口"))
    }

    func testSubwayExitsStillResolveAsSubway() {
        XCTAssertEqual(POIIconResolver.style(name: "Fengqi Road(Exit C2)", subtitle: "Hangzhou").kind, "subway")
        XCTAssertEqual(POIIconResolver.style(name: "凤起路地铁站A口").kind, "subway")
        XCTAssertEqual(POIIconResolver.style(name: "凤起路站(C2口)").kind, "subway")
        XCTAssertTrue(POIIconResolver.matchesSubwayExit("Fengqi Road(Exit C2)"))
        XCTAssertTrue(POIIconResolver.matchesSubwayExit("凤起路地铁站A口"))
        XCTAssertTrue(POIIconResolver.matchesSubwayExit("凤起路站(C2口)"))
        XCTAssertTrue(POIIconResolver.matchesSubwayExit("凤起路站A口"))
        XCTAssertEqual(POIIconResolver.style(name: "杭州东站地铁出口").kind, "subway")
    }

    func testLegacyInferredCategoryCodeIsIgnoredInFavorOfName() {
        var place = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "星巴克咖啡")
        place.categoryCode = "railway"
        XCTAssertEqual(POIIconResolver.style(for: place).kind, "cafe")

        place.categoryCode = "MKPOICategoryCafe"
        XCTAssertEqual(POIIconResolver.style(for: place).kind, "cafe")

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
        XCTAssertFalse(POIIconResolver.isStructuredCategoryCode("not-a-code"))
    }

    func testEnglishNonSubwayStationExitsResolveToTheirOwnCategory() {
        XCTAssertEqual(
            POIIconResolver.style(name: "Hangzhou East Railway Station Exit B").kind,
            "railway"
        )
        XCTAssertNotEqual(
            POIIconResolver.style(name: "Hangzhou East Railway Station Exit B").kind,
            "subway"
        )
        XCTAssertEqual(POIIconResolver.style(name: "Bus Station Exit 2").kind, "bus")
        XCTAssertNotEqual(POIIconResolver.style(name: "Bus Station Exit 2").kind, "subway")
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("Hangzhou East Railway Station Exit B"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("Bus Station Exit 2"))
        XCTAssertFalse(POIIconResolver.matchesSubwayExit("Gas Station Exit 1"))
        XCTAssertEqual(POIIconResolver.style(name: "Gas Station Exit 1").kind, "gas")
        XCTAssertEqual(POIIconResolver.style(name: "Airport Exit 3").kind, "airport")
    }

    func testDirectionalSubwayStationNamesAreNotExcluded() {
        XCTAssertEqual(POIIconResolver.style(name: "浦东站A口").kind, "subway")
        XCTAssertTrue(POIIconResolver.matchesSubwayExit("浦东站A口"))
        XCTAssertEqual(POIIconResolver.style(name: "Fengqi Road(Exit C2)", subtitle: "Hangzhou").kind, "subway")
        XCTAssertFalse(POIIconResolver.isNonSubwayStationExit("浦东站A口"))
        XCTAssertFalse(POIIconResolver.isNonSubwayStationExit("城北站"))
        XCTAssertFalse(POIIconResolver.isNonSubwayStationExit("江北站"))
    }
}
