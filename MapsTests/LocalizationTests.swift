import XCTest
@testable import Maps

final class LocalizationTests: XCTestCase {
    override func tearDown() {
        L10n.languageOverride = nil
        super.tearDown()
    }

    func testSystemLanguageResolutionPrefersChineseThenEnglish() {
        XCTAssertEqual(AppLanguage.resolve(preferredLanguages: ["zh-Hans"]), .chinese)
        XCTAssertEqual(AppLanguage.resolve(preferredLanguages: ["zh-CN"]), .chinese)
        XCTAssertEqual(AppLanguage.resolve(preferredLanguages: ["zh-Hant"]), .chinese)
        XCTAssertEqual(AppLanguage.resolve(preferredLanguages: ["en"]), .english)
        XCTAssertEqual(AppLanguage.resolve(preferredLanguages: ["en-US"]), .english)
        XCTAssertEqual(AppLanguage.resolve(preferredLanguages: ["ja-JP"]), .english)
        XCTAssertEqual(AppLanguage.resolve(preferredLanguages: []), .chinese)
    }

    func testChineseCopyMatchesTheOriginalInterface() {
        L10n.languageOverride = .chinese
        XCTAssertEqual(L10n.searchMaps, "搜索地图")
        XCTAssertEqual(L10n.startNavigation, "开始导航")
        XCTAssertEqual(L10n.endNavigation, "结束导航")
        XCTAssertEqual(L10n.settings, "设置")
        XCTAssertEqual(L10n.frequentPlaces, "常用地点")
        XCTAssertEqual(MapsFormatters.distance(147), "147 米")
        XCTAssertEqual(MapsFormatters.duration(90), "1 分钟")
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(147), "147米")
        XCTAssertEqual(L10n.headingTo("西湖"), "前往 西湖")
        XCTAssertEqual(TransportMode.driving.title, "驾车")
        XCTAssertEqual(PlaceCategory.all.first { $0.id == "food" }?.title, "美食")
    }

    func testEnglishCopyHasNo leftoverChineseInterfaceStrings() {
        L10n.languageOverride = .english
        let samples = [
            L10n.searchMaps,
            L10n.startNavigation,
            L10n.endNavigation,
            L10n.settings,
            L10n.frequentPlaces,
            L10n.profileAndSettings,
            L10n.returnToCurrentLocation,
            L10n.viewTransitInAppleMaps,
            L10n.locationDeniedAllowInSettings,
            L10n.missingAMapKey,
            L10n.arrivedAtDestination,
            L10n.headingTo("West Lake"),
            MapsFormatters.distance(147),
            MapsFormatters.distance(1500),
            MapsFormatters.duration(90),
            MapsFormatters.duration(3660),
            NavigationLiveActivityFormatting.compactDistance(147),
            NavigationLiveActivityFormatting.remainingTime(90),
            TransportMode.driving.title,
            TransportMode.walking.title,
            MapVisualStyle.standard.title,
            UIStyle.liquidGlass27.title,
            MapDataSource.appleMapKit.title,
            PlaceCategory.all.first { $0.id == "food" }?.title ?? "",
            FrequentSlotKind.home.title,
            L10n.appleTransitETASource
        ]
        for sample in samples {
            XCTAssertFalse(sample.containsChinese, sample)
            XCTAssertFalse(sample.isEmpty, sample)
        }
        XCTAssertEqual(L10n.searchMaps, "Search Maps")
        XCTAssertEqual(MapsFormatters.distance(147), "147 m")
        XCTAssertEqual(MapsFormatters.duration(90), "1 min")
        XCTAssertEqual(L10n.headingTo("West Lake"), "To West Lake")
    }
}

private extension String {
    var containsChinese: Bool {
        unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }
}
