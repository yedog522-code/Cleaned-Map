import Foundation
import Observation

@MainActor
@Observable
final class LibraryStore {
    private let favoritesKey = "maps.favorites"
    private let recentsKey = "maps.recents"
    private let frequentKey = "maps.frequentPlaces"
    private let maxRecents = 20
    private let defaults: UserDefaults

    var favorites: [Place] = []
    var recents: [Place] = []
    var homePlace: Place?
    var workPlace: Place?
    var schoolPlace: Place?
    var customFrequentPlaces: [FrequentPlace] = []

    /// Place IDs already looked up this session, including misses with no POI category.
    private var attemptedCategoryLookups: Set<String> = []
    /// Session cache of successfully resolved structured category codes, keyed by place ID.
    private var categoryLookupCache: [String: (category: String?, categoryCode: String)] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedFavorites = Self.load(key: favoritesKey, defaults: defaults)
        let loadedRecents = Self.load(key: recentsKey, defaults: defaults)
        favorites = loadedFavorites.map(Self.sanitizingCategoryCode)
        recents = loadedRecents.map(Self.sanitizingCategoryCode)
        let stored = Self.loadFrequent(defaults: defaults, key: frequentKey)
        homePlace = stored.home.map(Self.sanitizingCategoryCode)
        workPlace = stored.work.map(Self.sanitizingCategoryCode)
        schoolPlace = stored.school.map(Self.sanitizingCategoryCode)
        customFrequentPlaces = stored.custom.map { item in
            var sanitized = item
            sanitized.place = Self.sanitizingCategoryCode(item.place)
            return sanitized
        }
        if favorites != loadedFavorites || recents != loadedRecents {
            persist()
        }
        if homePlace != stored.home
            || workPlace != stored.work
            || schoolPlace != stored.school
            || customFrequentPlaces != stored.custom {
            persistFrequent()
        }
    }

    func place(for slot: FrequentSlotKind) -> Place? {
        switch slot {
        case .home: return homePlace
        case .work: return workPlace
        case .school: return schoolPlace
        }
    }

    func setPlace(_ place: Place, for slot: FrequentSlotKind) {
        let stored = Self.sanitizingCategoryCode(place)
        switch slot {
        case .home: homePlace = stored
        case .work: workPlace = stored
        case .school: schoolPlace = stored
        }
        persistFrequent()
    }

    func clearSlot(_ slot: FrequentSlotKind) {
        switch slot {
        case .home: homePlace = nil
        case .work: workPlace = nil
        case .school: schoolPlace = nil
        }
        persistFrequent()
    }

    func addCustomFrequent(title: String, place: Place) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = Self.sanitizingCategoryCode(place)
        let item = FrequentPlace(
            id: "custom-\(UUID().uuidString)",
            title: trimmed.isEmpty ? stored.name : trimmed,
            symbolName: "star.fill",
            place: stored
        )
        customFrequentPlaces.insert(item, at: 0)
        persistFrequent()
    }

    func updateCustomFrequent(id: String, title: String? = nil, place: Place? = nil) {
        guard let index = customFrequentPlaces.firstIndex(where: { $0.id == id }) else { return }
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { customFrequentPlaces[index].title = trimmed }
        }
        if let place {
            customFrequentPlaces[index].place = Self.sanitizingCategoryCode(place)
        }
        persistFrequent()
    }

    func removeCustomFrequent(id: String) {
        customFrequentPlaces.removeAll { $0.id == id }
        persistFrequent()
    }

    func isFavorite(_ place: Place) -> Bool {
        favorites.contains { $0.id == place.id || ($0.name == place.name && $0.point == place.point) }
    }

    func toggleFavorite(_ place: Place) {
        if isFavorite(place) {
            favorites.removeAll { $0.id == place.id || ($0.name == place.name && $0.point == place.point) }
        } else {
            favorites.insert(Self.sanitizingCategoryCode(place), at: 0)
        }
        persist()
    }

    /// Drop inferred `POIKind` strings left in `categoryCode` by intermediate builds.
    /// Genuine MapKit `MKPOICategory*` and AMap typecode / type values are preserved.
    static func sanitizingCategoryCode(_ place: Place) -> Place {
        var stored = place
        if POIIconResolver.isLegacyInferredCategoryCode(stored.categoryCode) {
            stored.categoryCode = nil
        }
        return stored
    }

    func addRecent(_ place: Place) {
        recents.removeAll { $0.id == place.id || ($0.name == place.name && $0.point == place.point) }
        recents.insert(Self.sanitizingCategoryCode(place), at: 0)
        if recents.count > maxRecents {
            recents = Array(recents.prefix(maxRecents))
        }
        persist()
    }

    func clearRecents() {
        recents = []
        persist()
    }

    func needsCategoryBackfill(_ place: Place) -> Bool {
        let sanitized = Self.sanitizingCategoryCode(place)
        return !POIIconResolver.isStructuredCategoryCode(sanitized.categoryCode)
    }

    func resetCategoryLookupSession() {
        attemptedCategoryLookups.removeAll()
        categoryLookupCache.removeAll()
    }

    /// Fetch real MapKit / AMap categories for saved places that still lack `categoryCode`.
    /// Successful lookups and definitive misses are remembered for the session.
    /// Failed or rate-limited lookups stay retryable.
    func backfillMissingCategories(
        lookup: (Place) async throws -> Place?,
        delayNanoseconds: UInt64 = 0,
        shouldApply: () -> Bool = { true }
    ) async {
        let candidates = savedPlacesNeedingCategory()
        var didUpdate = false
        var didLookup = false
        for place in candidates {
            guard shouldApply() else { return }
            let key = categoryLookupKey(for: place)
            if let cached = categoryLookupCache[key] {
                applyCategory(cached.category, code: cached.categoryCode, matching: place)
                didUpdate = true
                continue
            }
            guard !attemptedCategoryLookups.contains(key) else { continue }
            if didLookup, delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
                guard shouldApply() else { return }
            }
            didLookup = true
            let found: Place?
            do {
                found = try await lookup(place)
            } catch {
                continue
            }
            guard shouldApply() else { return }
            attemptedCategoryLookups.insert(key)
            guard let found,
                  POIIconResolver.namesMatch(found.name, place.name),
                  found.point.distance(to: place.point) <= POIIconResolver.categoryMatchMaxDistance,
                  let code = found.categoryCode,
                  POIIconResolver.isStructuredCategoryCode(code) else { continue }
            categoryLookupCache[key] = (found.category, code)
            applyCategory(found.category, code: code, matching: place)
            didUpdate = true
        }
        if didUpdate, shouldApply() {
            persist()
            persistFrequent()
        }
    }

    private func savedPlacesNeedingCategory() -> [Place] {
        var places = favorites + recents
        if let homePlace { places.append(homePlace) }
        if let workPlace { places.append(workPlace) }
        if let schoolPlace { places.append(schoolPlace) }
        places.append(contentsOf: customFrequentPlaces.map(\.place))
        var seen: Set<String> = []
        return places.filter { place in
            guard needsCategoryBackfill(place) else { return false }
            return seen.insert(categoryLookupKey(for: place)).inserted
        }
    }

    private func categoryLookupKey(for place: Place) -> String {
        if !place.id.isEmpty { return place.id }
        return "\(place.name)|\(place.point.latitude)|\(place.point.longitude)"
    }

    private func applyCategory(_ category: String?, code: String, matching place: Place) {
        func updated(_ candidate: Place) -> Place {
            guard candidate.id == place.id || (candidate.name == place.name && candidate.point == place.point) else {
                return candidate
            }
            var next = candidate
            next.categoryCode = code
            if let category, !category.isEmpty {
                next.category = category
            }
            return next
        }
        favorites = favorites.map(updated)
        recents = recents.map(updated)
        homePlace = homePlace.map(updated)
        workPlace = workPlace.map(updated)
        schoolPlace = schoolPlace.map(updated)
        customFrequentPlaces = customFrequentPlaces.map { item in
            var next = item
            next.place = updated(item.place)
            return next
        }
    }

    private func persist() {
        Self.save(favorites.map(Self.sanitizingCategoryCode), key: favoritesKey, defaults: defaults)
        Self.save(recents.map(Self.sanitizingCategoryCode), key: recentsKey, defaults: defaults)
    }

    private func persistFrequent() {
        let payload = FrequentPlacesPayload(
            home: homePlace.map(Self.sanitizingCategoryCode),
            work: workPlace.map(Self.sanitizingCategoryCode),
            school: schoolPlace.map(Self.sanitizingCategoryCode),
            custom: customFrequentPlaces.map { item in
                var sanitized = item
                sanitized.place = Self.sanitizingCategoryCode(item.place)
                return sanitized
            }
        )
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: frequentKey)
        }
    }

    private static func loadFrequent(defaults: UserDefaults, key: String) -> FrequentPlacesPayload {
        guard let data = defaults.data(forKey: key) else {
            return FrequentPlacesPayload(home: nil, work: nil, school: nil, custom: [])
        }
        return (try? JSONDecoder().decode(FrequentPlacesPayload.self, from: data))
            ?? FrequentPlacesPayload(home: nil, work: nil, school: nil, custom: [])
    }

    private static func load(key: String, defaults: UserDefaults) -> [Place] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Place].self, from: data)) ?? []
    }

    private static func save(_ places: [Place], key: String, defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(places) {
            defaults.set(data, forKey: key)
        }
    }
}

struct FrequentPlacesPayload: Codable, Equatable {
    var home: Place?
    var work: Place?
    var school: Place?
    var custom: [FrequentPlace]
}
