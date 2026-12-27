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
        XCTAssertEqual(POIIconResolver.style(for: stored).kind, "place")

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
        XCTAssertEqual(POIIconResolver.style(for: LibraryStore.sanitizingCategoryCode(stale)).kind, "place")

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
        XCTAssertEqual(POIIconResolver.style(for: store.favorites[0]).kind, "place")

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
        XCTAssertEqual(POIIconResolver.style(for: reloaded.favorites[0]).kind, "place")
    }

    func testLoadingFrequentPlacesStripsLegacyInferredCategoryCodes() throws {
        var home = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.15), name: "西湖")
        home.categoryCode = "park"
        var work = Place.fromCoordinate(.init(latitude: 30.28, longitude: 120.16), name: "公司")
        work.categoryCode = "building"
        var school = Place.fromCoordinate(.init(latitude: 30.26, longitude: 120.17), name: "浙江大学")
        school.categoryCode = "school"
        var customPlace = Place.fromCoordinate(.init(latitude: 30.25, longitude: 120.18), name: "星巴克咖啡")
        customPlace.categoryCode = "cafe"
        var structuredHome = home
        structuredHome.categoryCode = "110101"

        let payload = FrequentPlacesPayload(
            home: home,
            work: work,
            school: school,
            custom: [
                FrequentPlace(id: "custom-1", title: "咖啡", symbolName: "star.fill", place: customPlace)
            ]
        )
        defaults.set(try JSONEncoder().encode(payload), forKey: "maps.frequentPlaces")

        let store = LibraryStore(defaults: defaults)
        XCTAssertNil(store.homePlace?.categoryCode)
        XCTAssertNil(store.workPlace?.categoryCode)
        XCTAssertNil(store.schoolPlace?.categoryCode)
        XCTAssertNil(store.customFrequentPlaces.first?.place.categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: store.customFrequentPlaces[0].place).kind, "place")

        store.setPlace(structuredHome, for: .home)
        let reloaded = LibraryStore(defaults: defaults)
        XCTAssertEqual(reloaded.homePlace?.categoryCode, "110101")
        XCTAssertNil(reloaded.workPlace?.categoryCode)
        XCTAssertNil(reloaded.schoolPlace?.categoryCode)
        XCTAssertNil(reloaded.customFrequentPlaces.first?.place.categoryCode)
    }

    func testCategoryBackfillDeduplicatesLookupsAndPersistsStructuredCodes() async {
        var favorite = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.16), name: "柏悦酒店")
        favorite.id = "park-hyatt"
        var recent = favorite
        recent.categoryCode = nil
        var address = Place.fromCoordinate(.init(latitude: 30.25, longitude: 120.15), name: "文三路1号")
        address.id = "plain-address"

        let store = LibraryStore(defaults: defaults)
        store.toggleFavorite(favorite)
        store.addRecent(recent)
        store.addRecent(address)

        var lookupCount = 0
        await store.backfillMissingCategories { place in
            lookupCount += 1
            if place.id == "park-hyatt" {
                var found = place
                found.category = "酒店"
                found.categoryCode = "MKPOICategoryHotel"
                return found
            }
            return nil
        }

        XCTAssertEqual(lookupCount, 2)
        XCTAssertEqual(store.favorites.first?.categoryCode, "MKPOICategoryHotel")
        XCTAssertEqual(store.recents.first(where: { $0.id == "park-hyatt" })?.categoryCode, "MKPOICategoryHotel")
        XCTAssertNil(store.recents.first(where: { $0.id == "plain-address" })?.categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: store.favorites[0]).kind, "hotel")

        await store.backfillMissingCategories { _ in
            lookupCount += 1
            return nil
        }
        XCTAssertEqual(lookupCount, 2)

        let reloaded = LibraryStore(defaults: defaults)
        XCTAssertEqual(reloaded.favorites.first?.categoryCode, "MKPOICategoryHotel")
        XCTAssertEqual(reloaded.recents.first(where: { $0.id == "park-hyatt" })?.categoryCode, "MKPOICategoryHotel")
    }

    func testCategoryBackfillIgnoresNearbyDifferentPlace() async {
        var saved = Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "柏悦酒店")
        saved.id = "park-hyatt"
        let store = LibraryStore(defaults: defaults)
        store.toggleFavorite(saved)

        await store.backfillMissingCategories { _ in
            var nearby = Place.fromCoordinate(.init(latitude: 30.27415, longitude: 120.15515), name: "星巴克咖啡")
            nearby.categoryCode = "MKPOICategoryCafe"
            return nearby
        }
        XCTAssertNil(store.favorites.first?.categoryCode)
        XCTAssertEqual(POIIconResolver.style(for: store.favorites[0]).kind, "place")
    }

    func testCategoryBackfillRetriesFailedLookupsAndResetsOnDemand() async {
        var saved = Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "柏悦酒店")
        saved.id = "park-hyatt"
        let store = LibraryStore(defaults: defaults)
        store.toggleFavorite(saved)

        var lookupCount = 0
        await store.backfillMissingCategories { _ in
            lookupCount += 1
            throw MapDataError.throttled
        }
        XCTAssertEqual(lookupCount, 1)
        XCTAssertNil(store.favorites.first?.categoryCode)

        await store.backfillMissingCategories { place in
            lookupCount += 1
            var found = place
            found.category = "酒店"
            found.categoryCode = "MKPOICategoryHotel"
            return found
        }
        XCTAssertEqual(lookupCount, 2)
        XCTAssertEqual(store.favorites.first?.categoryCode, "MKPOICategoryHotel")

        store.resetCategoryLookupSession()
        store.favorites[0].categoryCode = nil
        await store.backfillMissingCategories { place in
            lookupCount += 1
            var found = place
            found.categoryCode = "MKPOICategoryHotel"
            return found
        }
        XCTAssertEqual(lookupCount, 3)
        XCTAssertEqual(store.favorites.first?.categoryCode, "MKPOICategoryHotel")
    }

    func testCancelledLookupCannotWriteOrCacheAMiss() async {
        let store = LibraryStore(defaults: defaults)
        store.addRecent(.fromCoordinate(.init(latitude: 30.27, longitude: 120.15), name: "广场"))
        let task = Task {
            await store.backfillMissingCategories { place in
                withUnsafeCurrentTask { $0?.cancel() }
                var old = place
                old.categoryCode = "150500"
                return old
            }
        }
        let result = await task.value
        XCTAssertEqual(result, .paused)
        XCTAssertNil(store.recents.first?.categoryCode)
        await store.backfillMissingCategories { place in
            var current = place
            current.categoryCode = "110101"
            return current
        }
        XCTAssertEqual(store.recents.first?.categoryCode, "110101")
    }

    func testBackfillDoesNotReplaceANewerCategoryOrADifferentPlaceWithReusedID() async {
        let store = LibraryStore(defaults: defaults)
        let original = Place.fromCoordinate(.init(latitude: 30.27, longitude: 120.15), name: "广场")
        store.setPlace(original, for: .home)
        store.setPlace(original, for: .work)
        await store.backfillMissingCategories { place in
            var updated = place
            updated.categoryCode = "110101"
            store.setPlace(updated, for: .home)
            var replacement = place
            replacement.name = "新地点"
            store.setPlace(replacement, for: .work)
            var stale = place
            stale.categoryCode = "150500"
            return stale
        }
        XCTAssertEqual(store.homePlace?.categoryCode, "110101")
        XCTAssertNil(store.workPlace?.categoryCode)
    }

    func testBackfillStopsOnRateLimitWithoutCachingTheFailure() async {
        let store = LibraryStore(defaults: defaults)
        store.addRecent(.fromCoordinate(.init(latitude: 30.27, longitude: 120.15)))
        store.addRecent(.fromCoordinate(.init(latitude: 30.28, longitude: 120.16)))
        var count = 0
        let limited = await store.backfillMissingCategories { _ in
            count += 1
            throw MapDataError.throttled
        }
        XCTAssertEqual(limited, .paused)
        XCTAssertEqual(count, 1)
        let retry = await store.backfillMissingCategories { _ in count += 1; return nil }
        XCTAssertEqual(retry, .completed)
        XCTAssertEqual(count, 3)
    }

    func testCategoryBackfillDoesNotApplyResultsAfterSourceInvalidation() async {
        var saved = Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "柏悦酒店")
        saved.id = "park-hyatt"
        let store = LibraryStore(defaults: defaults)
        store.toggleFavorite(saved)

        var allowApply = true
        await store.backfillMissingCategories(
            lookup: { place in
                allowApply = false
                var found = place
                found.categoryCode = "MKPOICategoryHotel"
                return found
            },
            shouldApply: { allowApply }
        )
        XCTAssertNil(store.favorites.first?.categoryCode)
    }
}
