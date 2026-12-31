import CoreLocation
import Foundation
import MapKit

// MARK: - Search, suggestions, and saved-place assignment

extension MapSession {
    func clearSearchText() {
        updateSearchText("")
        detent = .large
    }

    func updateSearchText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if panel == .search, isCompleting || !suggestions.isEmpty,
           trimmed == searchText.trimmingCharacters(in: .whitespacesAndNewlines) {
            searchText = text
            return
        }
        cancelSearchWork()
        searchText = text
        activeCategory = nil
        panel = .search
        if !searchResults.isEmpty { searchResults = [] }
        guard !trimmed.isEmpty else { return }
        isCompleting = true
        scheduleAutocomplete()
    }

    func scheduleAutocomplete() {
        guard !locationService.isBackgrounded else { return }
        let token = searchGeneration.value
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            guard let self, self.canApplySearch(token, in: .search) else { return }
            do {
                let items = try await self.provider.autocomplete(query: trimmed, near: self.searchCenter)
                guard self.canApplySearch(token, in: .search) else { return }
                self.suggestions = items.map { self.applyingCachedSuggestionCategory($0) }
                self.resolveSuggestionCategories(token: token)
            } catch {
                // Completion is optional. Keep the direct search action available.
                guard self.canApplySearch(token, in: .search) else { return }
            }
            self.isCompleting = false
        }
    }

    func submitSearch(_ query: String? = nil) {
        runSearch(text: query ?? searchText)
    }

    func searchCategory(_ category: PlaceCategory) {
        runSearch(text: category.title, category: category)
    }

    func retrySearch() {
        runSearch(text: searchText, category: activeCategory)
    }

    func chooseSuggestion(_ suggestion: SearchSuggestion) {
        if suggestion.point == nil, PlaceCategory.all.contains(where: { $0.title == suggestion.title }) {
            submitSearch(suggestion.title)
        } else {
            runSearch(text: suggestion.title, suggestion: suggestion)
        }
    }

    func runSearch(text: String, category: PlaceCategory? = nil, suggestion: SearchSuggestion? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        cancelSearchWork()
        searchText = text
        activeCategory = category
        if !searchResults.isEmpty { searchResults = [] }
        selectedPlace = nil
        panel = .results
        detent = .medium
        isSearching = true
        mayFitResponse = true
        let token = searchGeneration.value
        searchAwaitingFirstFix = suggestion == nil && !didApplyInitialLocation && locationService.coordinate == nil
        let center = searchCenter
        let region = visibleRegion
        searchTask = Task { [weak self] in
            guard let self, self.canApplySearch(token, in: .results) else { return }
            do {
                if let suggestion {
                    let place = try await self.provider.resolve(suggestion, near: center)
                    guard self.canApplySearch(token, in: .results) else { return }
                    if self.mayFitResponse {
                        self.selectPlace(place)
                    } else {
                        self.searchResults = [place]
                        self.isSearching = false
                    }
                    return
                }
                let places: [Place]
                if let category {
                    places = try await self.provider.nearby(category: category, near: center)
                } else {
                    places = try await self.provider.search(query: text, near: center, region: region)
                }
                guard self.canApplySearch(token, in: .results) else { return }
                guard !places.isEmpty else { throw MapDataError.noResults }
                self.searchResults = places
                self.isSearching = false
                if self.mayFitResponse {
                    self.followMode = .none
                    self.fit(places: places)
                }
            } catch {
                guard self.canApplySearch(token, in: .results) else { return }
                self.isSearching = false
                if MapDataError.shouldPauseLookups(error) { self.searchAwaitingFirstFix = false }
                self.searchError = MapDataError.searchFailure(error).errorDescription
            }
        }
    }

    func canApplySearch(_ token: Int, in expectedPanel: AppPanel) -> Bool {
        !Task.isCancelled && searchGeneration.isCurrent(token) && panel == expectedPanel
    }

    func selectPlace(_ place: Place) {
        stopNavigation()
        cancelSearchWork()
        pendingRecenter = false
        followMode = .none
        if let assignment = frequentAssignment {
            commitFrequentAssignment(place, target: assignment)
            return
        }
        cancelRouteWork(clearResults: true)
        selectedPlace = place
        searchResults = searchResults.contains(where: { $0.id == place.id }) ? searchResults : [place]
        library.addRecent(place)
        panel = .place
        detent = .medium
        look(at: place.coordinate, distance: is3D ? 900 : 1200)
        scheduleCategoryBackfill()
    }

    func pauseCategoryBackfill() {
        categoryBackfillTask?.cancel()
        categoryBackfillTask = nil
        categoryBackfillNeedsRerun = false
    }

    func scheduleCategoryBackfill() {
        guard !locationService.isBackgrounded, panel != .navigation else { return }
        guard categoryBackfillTask == nil else {
            categoryBackfillNeedsRerun = true
            return
        }
        categoryBackfillNeedsRerun = false
        categoryBackfillTask = Task { [weak self, library, provider] in
            repeat {
                guard !Task.isCancelled, self?.provider === provider else { return }
                self?.categoryBackfillNeedsRerun = false
                let result = await library.backfillMissingCategories(
                    lookup: { try await provider.lookupStructuredCategory(for: $0) },
                    delayNanoseconds: 350_000_000,
                    shouldApply: { self?.provider === provider }
                )
                // A cancelled task must never clear a replacement task's handle.
                guard !Task.isCancelled else { return }
                // After a pause, only a new scheduling event may restart lookups.
                if result == .paused { break }
            } while self?.categoryBackfillNeedsRerun == true
            self?.categoryBackfillNeedsRerun = false
            self?.categoryBackfillTask = nil
        }
    }

    func applyingCachedSuggestionCategory(_ suggestion: SearchSuggestion) -> SearchSuggestion {
        guard !POIIconResolver.isStructuredCategoryCode(suggestion.categoryCode),
              let cached = suggestionCategoryCache[SuggestionKey(suggestion)] else { return suggestion }
        var resolved = suggestion
        resolved.category = cached.category
        resolved.categoryCode = cached.categoryCode
        return resolved
    }

    func resolveSuggestionCategories(token: Int) {
        // Only MapKit completions have a follow-up category lookup.
        guard !locationService.isBackgrounded, provider.source == .appleMapKit else { return }
        let candidates = suggestions.prefix(6).enumerated().filter {
            $0.offset >= nextSuggestionCategoryIndex && !POIIconResolver.isStructuredCategoryCode($0.element.categoryCode)
        }
        guard !candidates.isEmpty else { return }
        suggestionCategoryTask = Task { [weak self, provider] in
            defer {
                // Completed misses and throttled lookups must not replay on every foreground.
                // A cancelled task may already have a replacement.
                if !Task.isCancelled { self?.suggestionCategoryTask = nil }
            }
            for (index, suggestion) in candidates {
                do {
                    // Allow a new fragment or a selection to cancel speculative lookups.
                    try await Task.sleep(for: .milliseconds(250))
                    guard let self, self.canApplySearch(token, in: .search), self.provider === provider else { return }
                    let resolved = try await provider.lookupSuggestionCategory(suggestion)
                    guard self.canApplySearch(token, in: .search), self.provider === provider,
                          self.suggestions.indices.contains(index), self.suggestions[index].id == suggestion.id else { return }
                    // A completed miss is final for this list. A cancelled lookup still needs to resume.
                    self.nextSuggestionCategoryIndex = index + 1
                    guard resolved.id == suggestion.id, let code = resolved.categoryCode,
                          POIIconResolver.isStructuredCategoryCode(code) else { continue }
                    let key = SuggestionKey(suggestion)
                    if key.canCache {
                        if self.suggestionCategoryCache.count >= 96 { self.suggestionCategoryCache.removeAll(keepingCapacity: true) }
                        self.suggestionCategoryCache[key] = (resolved.category, code)
                    }
                    var updated = suggestion
                    updated.category = resolved.category
                    updated.categoryCode = code
                    self.suggestions[index] = updated
                } catch {
                    if Task.isCancelled || MapDataError.shouldPauseLookups(error) { return }
                }
            }
        }
    }

    func beginFrequentAssignment(_ target: FrequentAssignmentTarget) {
        cancelSearchWork()
        searchResults = []
        _ = assignmentGeneration.bump()
        frequentAssignment = target
        switch target {
        case .customNew, .custom:
            break
        case .slot:
            pendingCustomFrequentTitle = target.title
        }
        panel = .search
        detent = .large
        searchText = ""
        suggestions = []
        pendingFrequentCurrentLocation = false
    }

    func cancelFrequentAssignment() {
        _ = assignmentGeneration.bump()
        cancelSearchWork()
        searchText = ""
        searchResults = []
        frequentAssignment = nil
        pendingCustomFrequentTitle = ""
        pendingFrequentCurrentLocation = false
        panel = .home
        detent = .medium
    }

    func assignFrequentUsingCurrentLocation() {
        guard frequentAssignment != nil else { return }
        guard let coordinate = locationService.freshCoordinate else {
            cancelSearchWork()
            if locationService.isDenied {
                bannerMessage = L10n.locationDeniedCannotUseCurrent
            } else {
                pendingFrequentCurrentLocation = true
                locationService.requestFreshFix()
                bannerMessage = L10n.fetchingLocation
            }
            return
        }
        pendingFrequentCurrentLocation = false
        reverseGeocode(coordinate, fallbackName: L10n.currentLocation, assignmentToken: assignmentGeneration.value)
    }

    func assignFrequentUsingMapCenter() {
        guard frequentAssignment != nil else { return }
        let coordinate = visibleRegion.center
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            bannerMessage = L10n.cannotReadMapCenter
            return
        }
        reverseGeocode(coordinate, fallbackName: L10n.mapCenter, assignmentToken: assignmentGeneration.value)
    }

    func openFrequentPlace(_ place: Place) {
        frequentAssignment = nil
        selectPlace(place)
    }

    func commitFrequentAssignment(_ place: Place, target: FrequentAssignmentTarget) {
        switch target {
        case .slot(let slot):
            library.setPlace(place, for: slot)
            bannerMessage = L10n.assignedSlot(slot.title, place: place.name)
        case .customNew:
            let title = pendingCustomFrequentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            library.addCustomFrequent(title: title.isEmpty ? place.name : title, place: place)
            bannerMessage = L10n.addedFrequentPlace
        case .custom(let id):
            let title = pendingCustomFrequentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            library.updateCustomFrequent(id: id, title: title.isEmpty ? nil : title, place: place)
            bannerMessage = L10n.updatedFrequentPlace
        }
        frequentAssignment = nil
        pendingCustomFrequentTitle = ""
        pendingFrequentCurrentLocation = false
        searchText = ""
        searchResults = []
        suggestions = []
        panel = .home
        detent = .medium
        look(at: place.coordinate, distance: is3D ? 900 : 1200)
        scheduleCategoryBackfill()
    }

    func toggleFavorite(_ place: Place) {
        library.toggleFavorite(place)
        scheduleCategoryBackfill()
    }

    func selectPlaceFromMapTap(_ coordinate: CLLocationCoordinate2D) {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        reverseGeocode(coordinate, fallbackName: L10n.droppedPin, assignmentToken: frequentAssignment == nil ? nil : assignmentGeneration.value)
    }

    func reverseGeocode(
        _ coordinate: CLLocationCoordinate2D,
        fallbackName: String,
        assignmentToken: Int?
    ) {
        cancelSearchWork()
        let token = reverseGeocodeGeneration.value
        reverseGeocodeTask = Task { [weak self] in
            guard let self, self.shouldApplyReverseGeocode(token: token, assignmentToken: assignmentToken) else { return }
            do {
                let place = try await self.provider.reverseGeocode(coordinate)
                guard self.shouldApplyReverseGeocode(token: token, assignmentToken: assignmentToken) else { return }
                self.selectPlace(place)
            } catch is CancellationError {
                return
            } catch {
                guard self.shouldApplyReverseGeocode(token: token, assignmentToken: assignmentToken) else { return }
                self.selectPlace(Place.fromCoordinate(coordinate, name: fallbackName))
            }
        }
    }

    func shouldApplyReverseGeocode(token: Int, assignmentToken: Int?) -> Bool {
        guard !Task.isCancelled, reverseGeocodeGeneration.isCurrent(token) else { return false }
        if let assignmentToken {
            return frequentAssignment != nil && assignmentGeneration.isCurrent(assignmentToken)
        }
        return frequentAssignment == nil
    }

    // A new selection, fragment or search supersedes *all* ways of looking up a place.
    func cancelSearchWork() {
        searchTask?.cancel()
        searchTask = nil
        suggestionCategoryTask?.cancel()
        suggestionCategoryTask = nil
        nextSuggestionCategoryIndex = 0
        reverseGeocodeTask?.cancel()
        reverseGeocodeTask = nil
        pendingFrequentCurrentLocation = false
        searchAwaitingFirstFix = false
        _ = searchGeneration.bump()
        _ = reverseGeocodeGeneration.bump()
        isSearching = false
        isCompleting = false
        searchError = nil
        if !suggestions.isEmpty { suggestions = [] }
    }
}
