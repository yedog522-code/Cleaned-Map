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
}
