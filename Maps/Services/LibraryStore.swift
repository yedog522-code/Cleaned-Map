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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = Self.load(key: favoritesKey, defaults: defaults)
        recents = Self.load(key: recentsKey, defaults: defaults)
        let stored = Self.loadFrequent(defaults: defaults, key: frequentKey)
        homePlace = stored.home
        workPlace = stored.work
        schoolPlace = stored.school
        customFrequentPlaces = stored.custom
    }

    func place(for slot: FrequentSlotKind) -> Place? {
        switch slot {
        case .home: return homePlace
        case .work: return workPlace
        case .school: return schoolPlace
        }
    }

    func setPlace(_ place: Place, for slot: FrequentSlotKind) {
        switch slot {
        case .home: homePlace = place
        case .work: workPlace = place
        case .school: schoolPlace = place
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
        let item = FrequentPlace(
            id: "custom-\(UUID().uuidString)",
            title: trimmed.isEmpty ? place.name : trimmed,
            symbolName: "star.fill",
            place: place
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
            customFrequentPlaces[index].place = place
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
            favorites.insert(Self.placeByPersistingCategory(place), at: 0)
        }
        persist()
    }

    /// Keep structured category fields, and fill them from the name when older records lack them.
    static func placeByPersistingCategory(_ place: Place) -> Place {
        var stored = place
        let style = POIIconResolver.style(for: place)
        if stored.categoryCode == nil || stored.categoryCode?.isEmpty == true {
            stored.categoryCode = style.kind == "place" ? stored.categoryCode : style.kind
        }
        return stored
    }

    func addRecent(_ place: Place) {
        recents.removeAll { $0.id == place.id || ($0.name == place.name && $0.point == place.point) }
        recents.insert(Self.placeByPersistingCategory(place), at: 0)
        if recents.count > maxRecents {
            recents = Array(recents.prefix(maxRecents))
        }
        persist()
    }

    func clearRecents() {
        recents = []
        persist()
    }

    private func persist() {
        Self.save(favorites, key: favoritesKey, defaults: defaults)
        Self.save(recents, key: recentsKey, defaults: defaults)
    }

    private func persistFrequent() {
        let payload = FrequentPlacesPayload(
            home: homePlace,
            work: workPlace,
            school: schoolPlace,
            custom: customFrequentPlaces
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
