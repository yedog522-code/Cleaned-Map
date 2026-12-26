import XCTest
@testable import Maps

@MainActor
final class LibraryStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "maps.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testFrequentPlacesPersistAcrossStoreInstances() {
        let home = Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "西湖")
        let gym = Place.fromCoordinate(.init(latitude: 30.2800, longitude: 120.1600), name: "健身房")

        let store = LibraryStore(defaults: defaults)
        store.setPlace(home, for: .home)
        store.addCustomFrequent(title: "  健身  ", place: gym)

        let reloaded = LibraryStore(defaults: defaults)
        XCTAssertEqual(reloaded.homePlace?.name, "西湖")
        XCTAssertEqual(reloaded.customFrequentPlaces.count, 1)
        XCTAssertEqual(reloaded.customFrequentPlaces.first?.title, "健身")
        XCTAssertNil(reloaded.workPlace)
    }

    func testClearingSlotAndRemovingCustomPlacePersists() {
        let work = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.15), name: "公司")
        let store = LibraryStore(defaults: defaults)
        store.setPlace(work, for: .work)
        store.addCustomFrequent(title: "客户", place: work)
        let customID = store.customFrequentPlaces[0].id

        store.clearSlot(.work)
        store.removeCustomFrequent(id: customID)

        let reloaded = LibraryStore(defaults: defaults)
        XCTAssertNil(reloaded.workPlace)
        XCTAssertTrue(reloaded.customFrequentPlaces.isEmpty)
    }

    func testEmptyCustomTitleFallsBackToPlaceName() {
        let place = Place.fromCoordinate(.init(latitude: 31.23, longitude: 121.47), name: "外滩")
        let store = LibraryStore(defaults: defaults)
        store.addCustomFrequent(title: "   ", place: place)
        XCTAssertEqual(store.customFrequentPlaces.first?.title, "外滩")
    }

    func testFavoritesAndRecentsPersist() {
        let place = Place.fromCoordinate(.init(latitude: 31.23, longitude: 121.47), name: "外滩")
        let store = LibraryStore(defaults: defaults)
        store.toggleFavorite(place)
        store.addRecent(place)

        let reloaded = LibraryStore(defaults: defaults)
        XCTAssertTrue(reloaded.isFavorite(place))
        XCTAssertEqual(reloaded.recents.first?.name, "外滩")
    }

    func testSanitizingCategoryCodeDoesNotWriteGuessedIconKind() {
        let guessed = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "星巴克咖啡")
        XCTAssertNil(guessed.categoryCode)
        let stored = LibraryStore.sanitizingCategoryCode(guessed)
        XCTAssertNil(stored.categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: stored).kind, "cafe")

        var structured = guessed
        structured.category = "咖啡"
        structured.categoryCode = "MKPOICategoryCafe"
        let kept = LibraryStore.sanitizingCategoryCode(structured)
        XCTAssertEqual(kept.categoryCode, "MKPOICategoryCafe")
        XCTAssertEqual(kept.category, "咖啡")
    }

    func testSanitizingCategoryCodeStripsLegacyInferredKindsAndKeepsStructuredCodes() {
        var stale = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "星巴克咖啡")
        stale.categoryCode = "cafe"
        XCTAssertNil(LibraryStore.sanitizingCategoryCode(stale).categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: LibraryStore.sanitizingCategoryCode(stale)).kind, "cafe")

        var mapKit = stale
        mapKit.category = "咖啡"
        mapKit.categoryCode = "MKPOICategoryCafe"
        XCTAssertEqual(LibraryStore.sanitizingCategoryCode(mapKit).categoryCode, "MKPOICategoryCafe")

        var amapCode = stale
        amapCode.categoryCode = "050500"
        XCTAssertEqual(LibraryStore.sanitizingCategoryCode(amapCode).categoryCode, "050500")

        var amapType = stale
        amapType.categoryCode = "餐饮服务;咖啡厅;咖啡厅"
        XCTAssertEqual(LibraryStore.sanitizingCategoryCode(amapType).categoryCode, "餐饮服务;咖啡厅;咖啡厅")
    }

    func testLoadingFavoritesAndRecentsStripsLegacyInferredCategoryCodes() throws {
        var staleFavorite = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "星巴克咖啡")
        staleFavorite.categoryCode = "cafe"
        var structuredRecent = Place.fromCoordinate(.init(latitude: 31.23, longitude: 121.47), name: "外滩")
        structuredRecent.category = "风景名胜"
        structuredRecent.categoryCode = "110200"
        var staleRecent = Place.fromCoordinate(.init(latitude: 30.25, longitude: 120.16), name: "杭州东站")
        staleRecent.categoryCode = "railway"

        defaults.set(try JSONEncoder().encode([staleFavorite]), forKey: "maps.favorites")
        defaults.set(try JSONEncoder().encode([structuredRecent, staleRecent]), forKey: "maps.recents")

        let store = LibraryStore(defaults: defaults)
        XCTAssertNil(store.favorites.first?.categoryCode)
        XCTAssertEqual(store.recents.first?.categoryCode, "110200")
        XCTAssertNil(store.recents.last?.categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: store.favorites[0]).kind, "cafe")

        let reloaded = LibraryStore(defaults: defaults)
        XCTAssertNil(reloaded.favorites.first?.categoryCode)
        XCTAssertEqual(reloaded.recents.first?.categoryCode, "110200")
        XCTAssertNil(reloaded.recents.last?.categoryCode)
    }

    func testSavingFavoritesStripsLegacyInferredCategoryCodes() {
        var stale = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "全季酒店")
        stale.categoryCode = "hotel"
        var structured = Place.fromCoordinate(.init(latitude: 30.28, longitude: 120.15), name: "龙翔桥")
        structured.categoryCode = "150500"

        let store = LibraryStore(defaults: defaults)
        store.toggleFavorite(stale)
        store.addRecent(structured)

        XCTAssertNil(store.favorites.first?.categoryCode)
        XCTAssertEqual(store.recents.first?.categoryCode, "150500")

        let reloaded = LibraryStore(defaults: defaults)
        XCTAssertNil(reloaded.favorites.first?.categoryCode)
        XCTAssertEqual(reloaded.recents.first?.categoryCode, "150500")
        XCTAssertEqual(POIIconResolver.style(for: reloaded.favorites[0]).kind, "hotel")
    }
}
