import CoreLocation
import Foundation
import MapKit
import Observation
import SwiftUI

@MainActor
@Observable
final class MapSession {
    let locationService: LocationService
    let library: LibraryStore
    let settings: SettingsStore

    var cameraPosition: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: MapSession.fallbackCoordinate,
            latitudinalMeters: 1800,
            longitudinalMeters: 1800
        )
    )
    @ObservationIgnored var visibleRegion = MKCoordinateRegion(
        center: MapSession.fallbackCoordinate,
        latitudinalMeters: 1800,
        longitudinalMeters: 1800
    )

    var visualStyle: MapVisualStyle = .standard
    var is3D = true
    var followMode: FollowMode = .none
    var navigationMapOrientation: NavigationMapOrientation = .compass
    var navigationPerspective: NavigationMapPerspective = .threeD
    var showNavigationRouteDetails = false
    var mapCameraHeading: CLLocationDirection = 0
    @ObservationIgnored private var navigationCamera: MapCamera?
    var panel: AppPanel = .home
    var detent: SheetDetent = .collapsed

    private(set) var searchText = ""
    private(set) var isCompleting = false
    private(set) var searchError: String?
    var suggestions: [SearchSuggestion] = []
    var searchResults: [Place] = []
    var selectedPlace: Place?
    var isSearching = false
    var bannerMessage: String?

    var transportMode: TransportMode = .driving {
        didSet {
            if transportMode != oldValue && panel == .directions {
                selectedRouteIndex = 0
                planRoutes()
            }
        }
    }
    var routes: [PlannedRoute] = []
    var selectedRouteIndex = 0
    var isPlanningRoute = false
    var routeError: String?
    var navigationStepIndex = 0
    private(set) var navigationProgress: NavigationProgress?

    var showStyleSheet = false
    var showProfileSheet = false
    var frequentAssignment: FrequentAssignmentTarget?
    var pendingCustomFrequentTitle = ""
    var transitAssistMessage: String?
    var showsTransitAssistActions = false
    var keyboardDismissToken = 0

    var mapSize = CGSize(width: 390, height: 844)
    var mapTopInset: CGFloat = 120
    var mapBottomInset: CGFloat = 140

    private var provider: MapDataProvider
    private let amapTransitProvider: MapDataProvider
    private var routeAwaitingFix = false
    private var lastRouteOrigin: CLLocationCoordinate2D?
    private var lastRouteDestinationID: String?
    private var lastRouteMode: TransportMode?
    private var navigationCameraDistance = NavigationCameraFraming.defaultDistance
    private let usesInjectedProvider: Bool
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var activeCategory: PlaceCategory?
    private var routeTask: Task<Void, Never>?
    private var reverseGeocodeTask: Task<Void, Never>?
    private var searchGeneration = RequestGeneration()
    private var routeGeneration = RequestGeneration()
    private var reverseGeocodeGeneration = RequestGeneration()
    private var assignmentGeneration = RequestGeneration()
    private var categoryBackfillGeneration = RequestGeneration()
    private var categoryBackfillSequence = 0
    private var categoryBackfillInFlightSequence: Int?
    private var categoryBackfillNeedsRerun = false
    @ObservationIgnored private var categoryBackfillProvider: MapDataProvider?
    @ObservationIgnored private var suggestionCategoryTask: Task<Void, Never>?
    private var suggestionCategoryCache: [String: (category: String?, categoryCode: String)] = [:]
    private var didApplyInitialLocation = false
    private var searchAwaitingFirstFix = false
    private var pendingRecenter = false
    @ObservationIgnored private var mayFitResponse = false
    private var pendingFrequentCurrentLocation = false

    static let fallbackCoordinate = CLLocationCoordinate2D(latitude: 31.230416, longitude: 121.473701)

    init(
        provider: MapDataProvider? = nil,
        library: LibraryStore? = nil,
        settings: SettingsStore? = nil,
        locationService: LocationService? = nil,
        amapTransitProvider: MapDataProvider? = nil
    ) {
        let resolvedLibrary = library ?? LibraryStore()
        let resolvedSettings = settings ?? SettingsStore()
        self.library = resolvedLibrary
        self.settings = resolvedSettings
        self.locationService = locationService ?? LocationService()
        self.amapTransitProvider = amapTransitProvider ?? AMapWebProvider(settings: resolvedSettings)
        if let provider {
            self.provider = provider
            usesInjectedProvider = true
        } else {
            self.provider = MapProviderRegistry.provider(for: resolvedSettings.dataSource, settings: resolvedSettings)
            usesInjectedProvider = false
        }
        self.locationService.onUpdate = { [weak self] in self?.handleLocationUpdate() }
        Task { await self.backfillLibraryCategories() }
    }

    var currentProvider: MapDataProvider { provider }

    private var searchCenter: CLLocationCoordinate2D {
        if !cameraPosition.positionedByUser, let coordinate = locationService.coordinate {
            return coordinate
        }
        if CLLocationCoordinate2DIsValid(visibleRegion.center) {
            return visibleRegion.center
        }
        return Self.fallbackCoordinate
    }

    var selectedRoute: PlannedRoute? {
        guard routes.indices.contains(selectedRouteIndex) else { return nil }
        return routes[selectedRouteIndex]
    }

    var currentNavigationStep: RouteStep? {
        guard let route = selectedRoute, route.steps.indices.contains(navigationStepIndex) else { return nil }
        return route.steps[navigationStepIndex]
    }

    var mapStyle: MapStyle {
        let elevation: MapStyle.Elevation = is3D ? .realistic : .flat
        switch visualStyle {
        case .standard:
            return .standard(elevation: elevation, pointsOfInterest: .all, showsTraffic: false)
        case .driving:
            return .standard(elevation: elevation, emphasis: .muted, pointsOfInterest: .all, showsTraffic: true)
        case .transit:
            return .standard(
                elevation: elevation,
                pointsOfInterest: .including([.publicTransport, .parking, .airport, .hospital])
            )
        case .satellite:
            return is3D ? .hybrid(elevation: .realistic, pointsOfInterest: .all, showsTraffic: visualStyle == .driving) : .imagery(elevation: .flat)
        }
    }

    func onAppear() {
        locationService.requestIfNeeded()
        NavigationLiveActivityManager.shared.endStaleActivities()
        if !didApplyInitialLocation { applyPitch() }
        Task { await backfillLibraryCategories() }
    }

    private func refreshProvider() {
        cancelSearchWork()
        cancelRouteWork(clearResults: panel == .directions)
        if !usesInjectedProvider {
            provider = MapProviderRegistry.provider(for: settings.dataSource, settings: settings)
        }
        resumeVisibleQueriesAfterProviderChange()
    }

    func setAMapKey(_ key: String) {
        settings.setAMapKey(key)
        if settings.dataSource == .amap || (panel == .directions && transportMode == .transit) {
            refreshProvider()
        }
        bannerMessage = settings.hasAMapKey ? "高德 Key 已保存到本机" : "已清除高德 Key"
    }

    func setDataSource(_ source: MapDataSource) {
        settings.dataSource = source
        refreshProvider()
        library.resetCategoryLookupSession()
        suggestionCategoryCache.removeAll()
        _ = categoryBackfillGeneration.bump()
        categoryBackfillSequence += 1
        categoryBackfillInFlightSequence = nil
        categoryBackfillNeedsRerun = false
        Task { await backfillLibraryCategories() }
        if source == .amap && !settings.hasAMapKey {
            bannerMessage = MapDataError.missingAMapKey.errorDescription
        } else {
            bannerMessage = "已切换到\(source.title)"
        }
    }

    private func handleLocationUpdate() {
        if routeAwaitingFix, panel == .directions { planRoutes() }
        if panel == .directions,
           !isPlanningRoute,
           let planned = lastRouteOrigin,
           let coordinate = locationService.coordinate,
           GeoPoint(planned).distance(to: GeoPoint(coordinate)) > 45 {
            planRoutes()
        }
        guard let coordinate = locationService.coordinate else {
            if locationService.isDenied {
                if pendingRecenter || pendingFrequentCurrentLocation {
                    bannerMessage = "定位权限未开启，请在系统设置中允许「地图」使用位置。"
                }
                pendingRecenter = false
                pendingFrequentCurrentLocation = false
                followMode = .none
                if cameraPosition.followsUserLocation { cameraPosition = .region(visibleRegion) }
            }
            return
        }

        if pendingFrequentCurrentLocation, frequentAssignment != nil {
            assignFrequentUsingCurrentLocation()
        }
        if searchAwaitingFirstFix, panel == .results {
            retrySearch()
        }
        if pendingRecenter || (!didApplyInitialLocation && panel == .home && selectedPlace == nil) {
            pendingRecenter = false
            followMode = .follow
            applyNativeFollowCamera()
        }
        if !didApplyInitialLocation { didApplyInitialLocation = true }
        if panel == .navigation {
            updateNavigationProgress(coordinate: coordinate)
            if followMode != .none {
                applyNavigationCamera()
            }
        }
    }

    func updateMapViewport(size: CGSize, topInset: CGFloat, bottomInset: CGFloat) {
        let sizeChanged = abs(mapSize.width - size.width) > 0.5 || abs(mapSize.height - size.height) > 0.5
        let insetChanged = abs(mapTopInset - topInset) > 0.5 || abs(mapBottomInset - bottomInset) > 0.5
        guard sizeChanged || insetChanged else { return }
        mapSize = size
        mapTopInset = topInset
        mapBottomInset = bottomInset
        if panel == .navigation, followMode != .none {
            applyNavigationCamera()
            return
        }
        // Safe area changes move the native tracking center without restarting follow.
        guard followMode == .none, !cameraPosition.positionedByUser else { return }
        if panel == .directions, let route = selectedRoute {
            fit(route: route)
        } else if let place = selectedPlace, panel == .place {
            look(at: place.coordinate, distance: is3D ? 900 : 1200)
        }
    }

    func recenterOnUser() {
        locationService.requestFreshFix()
        dismissKeyboard()
        if locationService.isDenied {
            pendingRecenter = false
            followMode = .none
            bannerMessage = "定位权限未开启，请在系统设置中允许「地图」使用位置。"
            return
        }
        if detent == .large { detent = .medium }
        mayFitResponse = false
        guard locationService.coordinate != nil else {
            pendingRecenter = true
            followMode = .follow
            bannerMessage = locationService.authorization == .notDetermined
                ? "请允许地图使用位置，以便显示当前位置。" : "正在获取当前位置…"
            return
        }
        didApplyInitialLocation = true
        pendingRecenter = false
        followMode = followMode == .follow ? .heading : .follow
        applyNativeFollowCamera()
    }

    /// Returns the map to the current location and resumes the active follow mode.
    /// During navigation this restores the heading choice instead of cycling modes.
    func returnToCurrentLocation() {
        if panel == .navigation {
            locationService.requestFreshFix()
            dismissKeyboard()
            if locationService.isDenied {
                followMode = .none
                bannerMessage = "定位权限未开启，请在系统设置中允许「地图」使用位置。"
                return
            }
            followMode = navigationMapOrientation == .compass ? .heading : .follow
            applyNavigationCamera()
            return
        }
        recenterOnUser()
    }

    func setNavigationMapOrientation(_ orientation: NavigationMapOrientation) {
        navigationMapOrientation = orientation
        guard panel == .navigation else { return }
        followMode = orientation == .compass ? .heading : .follow
        applyNavigationCamera()
    }

    func setNavigationPerspective(_ perspective: NavigationMapPerspective) {
        navigationPerspective = perspective
        guard panel == .navigation else { return }
        if followMode != .none {
            applyNavigationCamera()
        } else if var camera = cameraPosition.camera ?? navigationCamera {
            camera.pitch = perspective.pitch
            cameraPosition = .camera(camera)
        }
    }

    func updateMapCamera(_ camera: MapCamera) {
        navigationCamera = camera
        if panel == .navigation {
            navigationCameraDistance = NavigationCameraFraming.clampedDistance(camera.distance)
        }
        updateMapCameraHeading(camera.heading)
    }

    func updateMapCameraHeading(_ heading: CLLocationDirection) {
        guard heading >= 0, abs(mapCameraHeading - heading) > 0.5 else { return }
        mapCameraHeading = heading
    }

    func userDidPanMap() {
        // MapKit already moved the camera. Never restore an earlier visible region here.
        mayFitResponse = false
        didApplyInitialLocation = true
        pendingRecenter = false
        searchAwaitingFirstFix = false
        if followMode != .none { followMode = .none }
    }

    func dismissKeyboard() {
        keyboardDismissToken += 1
    }

    func toggle3D() {
        is3D.toggle()
        applyPitch()
    }

    func applyVisualStyle(_ style: MapVisualStyle) {
        visualStyle = style
        if style == .satellite {
            is3D = true
        }
        applyPitch()
    }

    func openSearch() {
        if panel != .search { updateSearchText(searchText) }
        detent = .large
    }

    func collapseHome() {
        cancelAllWork()
        dismissKeyboard()
        searchText = ""
        searchResults = []
        selectedPlace = nil
        panel = .home
        detent = .collapsed
        if !cameraPosition.followsUserLocation { followMode = .none }
        frequentAssignment = nil
        pendingCustomFrequentTitle = ""
        navigationStepIndex = 0
        navigationProgress = nil
        showNavigationRouteDetails = false
        navigationPerspective = .threeD
        NavigationLiveActivityManager.shared.end()
        locationService.setNavigating(false)
        pendingRecenter = false
    }

    func clearSearchText() {
        updateSearchText("")
        detent = .large
    }

    func updateSearchText(_ text: String) {
        cancelSearchWork()
        searchText = text
        activeCategory = nil
        panel = .search
        if !searchResults.isEmpty { searchResults = [] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isCompleting = true
        let token = searchGeneration.value
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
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

    private func runSearch(text: String, category: PlaceCategory? = nil, suggestion: SearchSuggestion? = nil) {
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
                self.searchError = MapDataError.searchFailure(error).errorDescription
            }
        }
    }

    private func canApplySearch(_ token: Int, in expectedPanel: AppPanel) -> Bool {
        !Task.isCancelled && searchGeneration.isCurrent(token) && panel == expectedPanel
    }

    func selectPlace(_ place: Place) {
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
        Task { await backfillLibraryCategories() }
    }

    func backfillLibraryCategories() async {
        if categoryBackfillInFlightSequence != nil, categoryBackfillProvider === provider {
            categoryBackfillNeedsRerun = true
            return
        }
        categoryBackfillSequence += 1
        let sequence = categoryBackfillSequence
        let token = categoryBackfillGeneration.value
        let provider = self.provider
        categoryBackfillInFlightSequence = sequence
        categoryBackfillProvider = provider
        categoryBackfillNeedsRerun = false
        await library.backfillMissingCategories(
            lookup: { place in
                try await provider.lookupStructuredCategory(for: place)
            },
            delayNanoseconds: 350_000_000,
            shouldApply: { [weak self] in
                guard let self else { return false }
                return self.categoryBackfillGeneration.isCurrent(token)
                    && self.categoryBackfillSequence == sequence
                    && self.provider === provider
            }
        )
        let isCurrent = categoryBackfillInFlightSequence == sequence
        let shouldRerun = isCurrent
            && categoryBackfillNeedsRerun
            && categoryBackfillGeneration.isCurrent(token)
            && self.provider === provider
        if isCurrent {
            categoryBackfillInFlightSequence = nil
            categoryBackfillProvider = nil
            categoryBackfillNeedsRerun = false
        }
        if shouldRerun {
            await backfillLibraryCategories()
        }
    }

    private func applyingCachedSuggestionCategory(_ suggestion: SearchSuggestion) -> SearchSuggestion {
        guard !POIIconResolver.isStructuredCategoryCode(suggestion.categoryCode),
              let cached = suggestionCategoryCache[suggestionCategoryKey(suggestion)] else {
            return suggestion
        }
        var resolved = suggestion
        resolved.category = cached.category
        resolved.categoryCode = cached.categoryCode
        return resolved
    }

    private func suggestionCategoryKey(_ suggestion: SearchSuggestion) -> String {
        "\(suggestion.title)|\(suggestion.subtitle)"
    }

    private func resolveSuggestionCategories(token: Int) {
        suggestionCategoryTask?.cancel()
        suggestionCategoryTask = Task { [weak self] in
            guard let self else { return }
            let provider = self.provider
            let visibleCount = min(self.suggestions.count, 6)
            for index in 0..<visibleCount {
                guard !Task.isCancelled, self.canApplySearch(token, in: .search), self.provider === provider else { return }
                let suggestion = self.suggestions[index]
                if POIIconResolver.isStructuredCategoryCode(suggestion.categoryCode) { continue }
                if index > 0 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled, self.canApplySearch(token, in: .search), self.provider === provider else { return }
                }
                do {
                    let resolved = try await provider.lookupSuggestionCategory(suggestion)
                    guard !Task.isCancelled, self.canApplySearch(token, in: .search), self.provider === provider else { return }
                    guard POIIconResolver.isStructuredCategoryCode(resolved.categoryCode),
                          let code = resolved.categoryCode else { continue }
                    self.suggestionCategoryCache[self.suggestionCategoryKey(suggestion)] = (resolved.category, code)
                    if self.suggestions.indices.contains(index), self.suggestions[index].id == suggestion.id {
                        self.suggestions[index] = resolved
                    }
                } catch {
                    continue
                }
            }
        }
    }

    func beginFrequentAssignment(_ target: FrequentAssignmentTarget) {
        cancelSearchWork()
        searchResults = []
        _ = assignmentGeneration.bump()
        frequentAssignment = target
        pendingCustomFrequentTitle = target.title == "常用地点" ? pendingCustomFrequentTitle : target.title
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
        guard let coordinate = locationService.coordinate else {
            cancelSearchWork()
            if locationService.isDenied {
                bannerMessage = "定位权限未开启，无法使用当前位置。"
            } else {
                pendingFrequentCurrentLocation = true
                locationService.requestFreshFix()
                bannerMessage = "正在获取当前位置…"
            }
            return
        }
        pendingFrequentCurrentLocation = false
        reverseGeocode(coordinate, fallbackName: "当前位置", assignmentToken: assignmentGeneration.value)
    }

    func assignFrequentUsingMapCenter() {
        guard frequentAssignment != nil else { return }
        let coordinate = visibleRegion.center
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            bannerMessage = "暂时无法读取地图中心，请移动地图后重试。"
            return
        }
        reverseGeocode(coordinate, fallbackName: "地图中心", assignmentToken: assignmentGeneration.value)
    }

    func openFrequentPlace(_ place: Place) {
        frequentAssignment = nil
        selectPlace(place)
    }

    private func commitFrequentAssignment(_ place: Place, target: FrequentAssignmentTarget) {
        switch target {
        case .slot(let slot):
            library.setPlace(place, for: slot)
            bannerMessage = "已将\(slot.title)设为\(place.name)"
        case .customNew:
            let title = pendingCustomFrequentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            library.addCustomFrequent(title: title.isEmpty ? place.name : title, place: place)
            bannerMessage = "已添加常用地点"
        case .custom(let id):
            let title = pendingCustomFrequentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            library.updateCustomFrequent(id: id, title: title.isEmpty ? nil : title, place: place)
            bannerMessage = "已更新常用地点"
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
        Task { await backfillLibraryCategories() }
    }

    func toggleFavorite(_ place: Place) {
        library.toggleFavorite(place)
        Task { await backfillLibraryCategories() }
    }

    func selectPlaceFromMapTap(_ coordinate: CLLocationCoordinate2D) {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        reverseGeocode(coordinate, fallbackName: "地图选点", assignmentToken: frequentAssignment == nil ? nil : assignmentGeneration.value)
    }

    func startDirections(to place: Place? = nil) {
        if let place {
            selectedPlace = place
        }
        guard selectedPlace != nil else { return }
        if selectedPlace?.id != lastRouteDestinationID {
            selectedRouteIndex = 0
        }
        cancelSearchWork()
        pendingRecenter = false
        followMode = .none
        panel = .directions
        detent = .medium
        if let selectedPlace {
            searchResults = [selectedPlace]
        }
        planRoutes()
    }

    func planRoutes() {
        guard panel == .directions, let destination = selectedPlace else { return }
        cancelRouteWork(clearResults: true)
        let token = routeGeneration.value
        let mode = transportMode
        detent = .large

        // The visible region is often centered on the destination. It isn't a route origin.
        guard let origin = locationService.coordinate else {
            routeAwaitingFix = !locationService.isDenied
            routeError = routeAwaitingFix ? "正在获取当前位置，定位后将自动规划路线。" : "请在系统设置中允许「地图」使用位置。"
            showsTransitAssistActions = mode == .transit
            if routeAwaitingFix { locationService.requestFreshFix() }
            return
        }

        // Ask Core Location for a fresh navigation-grade fix. A later update
        // replans only when that fix moves the origin by more than 45 m.
        locationService.requestFreshFix()
        lastRouteOrigin = origin
        isPlanningRoute = true
        mayFitResponse = true
        let useAMapTransit = mode == .transit && settings.dataSource == .appleMapKit && settings.hasAMapKey
        let planner = useAMapTransit ? amapTransitProvider : provider
        routeTask = Task { [weak self] in
            guard let self, self.shouldApplyRouteResult(token: token, mode: mode, destinationID: destination.id) else { return }
            do {
                let planned = try await planner.routes(from: origin, to: destination, mode: mode)
                guard self.shouldApplyRouteResult(token: token, mode: mode, destinationID: destination.id) else { return }
                guard !planned.isEmpty else { throw MapDataError.noResults }
                self.applyPlannedRoutes(
                    planned,
                    usedAMapTransit: useAMapTransit || (mode == .transit && planner.source == .amap),
                    destinationID: destination.id,
                    mode: mode
                )
            } catch {
                guard self.shouldApplyRouteResult(token: token, mode: mode, destinationID: destination.id) else { return }
                let fallback = await self.fallbackToAMapIfNeeded(
                    origin: origin,
                    destination: destination,
                    mode: mode,
                    token: token
                )
                if fallback.succeeded { return }
                self.isPlanningRoute = false
                self.showsTransitAssistActions = mode == .transit
                self.routeError = Self.routeFailureMessage(
                    error: error,
                    origin: origin,
                    mode: mode,
                    dataSource: self.settings.dataSource,
                    hasAMapKey: self.settings.hasAMapKey,
                    amapFallbackError: fallback.error
                )
            }
        }
    }

    static func routeFailureMessage(
        error: Error,
        origin: CLLocationCoordinate2D,
        mode: TransportMode,
        dataSource: MapDataSource,
        hasAMapKey: Bool,
        amapFallbackError: Error? = nil
    ) -> String {
        if mode == .transit && !hasAMapKey {
            return "暂时无法获取公交预计时间。可在 Apple 地图中查看，或填写高德 Key 获取换乘方案。"
        }
        if let amapFallbackError {
            return amapFailureMessage(amapFallbackError)
        }
        if case .amap(let message) = error as? MapDataError {
            return message
        }
        if case .missingAMapKey = error as? MapDataError {
            return MapDataError.missingAMapKey.errorDescription ?? "尚未填写高德 Web 服务 API Key。"
        }
        if isNetworkFailure(error) {
            return "暂时无法规划路线，请检查网络或更换出行方式后重试。"
        }
        if mode != .transit,
           dataSource == .appleMapKit,
           CoordinateTransform.isInChina(origin),
           isDirectionsUnavailable(error) {
            if hasAMapKey {
                return "暂时无法规划路线，请稍后重试或更换出行方式。"
            }
            return "当前地区 Apple 地图无法规划路线。可在设置中填写高德 Key 后重试。"
        }
        if mode == .transit {
            return "高德暂时无法规划公交路线，请稍后重试或在 Apple 地图中查看。"
        }
        return "暂时无法规划路线，请检查网络或更换出行方式后重试。"
    }

    static func isNetworkFailure(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return true
            default:
                break
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return true
        }
        if case .network = error as? MapDataError {
            return true
        }
        return false
    }

    static func isDirectionsUnavailable(_ error: Error) -> Bool {
        if let mapError = error as? MKError, mapError.code == .directionsNotFound {
            return true
        }
        let nsError = error as NSError
        if nsError.domain == MKErrorDomain, nsError.code == MKError.Code.directionsNotFound.rawValue {
            return true
        }
        if nsError.domain == "GEOErrorDomain", nsError.code == -7 {
            return true
        }
        return false
    }

    private static func amapFailureMessage(_ error: Error) -> String {
        if case .amap(let message) = error as? MapDataError {
            return message
        }
        if case .missingAMapKey = error as? MapDataError {
            return MapDataError.missingAMapKey.errorDescription ?? "尚未填写高德 Web 服务 API Key。"
        }
        if isNetworkFailure(error) {
            return "暂时无法规划路线，请检查网络或更换出行方式后重试。"
        }
        if let description = (error as? LocalizedError)?.errorDescription, !description.isEmpty {
            return description
        }
        return "高德暂时无法规划路线，请稍后重试或更换出行方式。"
    }

    private func applyPlannedRoutes(
        _ planned: [PlannedRoute],
        usedAMapTransit: Bool,
        sourceLabel: String? = nil,
        destinationID: String,
        mode: TransportMode
    ) {
        var routes = planned
        if usedAMapTransit {
            for index in routes.indices { routes[index].sourceLabel = "公交路线由高德提供" }
        } else if let sourceLabel {
            for index in routes.indices { routes[index].sourceLabel = sourceLabel }
        }
        let sameTrip = lastRouteDestinationID == destinationID && lastRouteMode == mode
        self.routes = routes
        if !(sameTrip && routes.indices.contains(selectedRouteIndex)) {
            selectedRouteIndex = 0
        }
        lastRouteDestinationID = destinationID
        lastRouteMode = mode
        isPlanningRoute = false
        showsTransitAssistActions = routes.first?.isETAOnly == true
        transitAssistMessage = routes.first?.sourceLabel
        detent = .large
        if let plannedOrigin = lastRouteOrigin,
           let current = locationService.coordinate,
           panel == .directions,
           GeoPoint(plannedOrigin).distance(to: GeoPoint(current)) > 45 {
            planRoutes()
            return
        }
        if mayFitResponse {
            followMode = .none
            fit(route: selectedRoute ?? routes.first)
        }
    }

    private func fallbackToAMapIfNeeded(
        origin: CLLocationCoordinate2D,
        destination: Place,
        mode: TransportMode,
        token: Int
    ) async -> (succeeded: Bool, error: Error?) {
        guard !usesInjectedProvider,
              mode != .transit,
              settings.dataSource == .appleMapKit,
              settings.hasAMapKey,
              CoordinateTransform.isInChina(origin) else { return (false, nil) }
        do {
            let planned = try await amapTransitProvider.routes(from: origin, to: destination, mode: mode)
            guard shouldApplyRouteResult(token: token, mode: mode, destinationID: destination.id) else { return (true, nil) }
            guard !planned.isEmpty else { return (false, MapDataError.noResults) }
            applyPlannedRoutes(
                planned,
                usedAMapTransit: false,
                sourceLabel: "路线由高德提供",
                destinationID: destination.id,
                mode: mode
            )
            return (true, nil)
        } catch {
            return (false, error)
        }
    }

    private func shouldApplyRouteResult(token: Int, mode: TransportMode, destinationID: String) -> Bool {
        !Task.isCancelled
            && routeGeneration.isCurrent(token)
            && transportMode == mode
            && selectedPlace?.id == destinationID
            && panel == .directions
    }

    func openTransitInAppleMaps() {
        guard let destination = selectedPlace, CLLocationCoordinate2DIsValid(destination.coordinate) else { return }
        let sourceItem = MKMapItem.forCurrentLocation()
        let destinationItem = MKMapItem(placemark: MKPlacemark(coordinate: destination.coordinate))
        destinationItem.name = destination.name
        MKMapItem.openMaps(
            with: [sourceItem, destinationItem],
            launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit]
        )
    }

    func openAMapKeySettings() {
        showProfileSheet = true
    }

    func selectRoute(_ index: Int) {
        guard routes.indices.contains(index) else { return }
        selectedRouteIndex = index
        fit(route: routes[index])
    }

    func startNavigation() {
        guard let route = selectedRoute, !route.isETAOnly else { return }
        panel = .navigation
        detent = .collapsed
        searchResults = selectedPlace.map { [$0] } ?? []
        navigationStepIndex = 0
        navigationProgress = nil
        navigationMapOrientation = .compass
        navigationPerspective = .threeD
        showNavigationRouteDetails = false
        followMode = .heading
        navigationCameraDistance = NavigationCameraFraming.defaultDistance
        locationService.setNavigating(true, walking: transportMode == .walking)
        locationService.startHeadingUpdates()
        applyNavigationCamera()
        if let coordinate = locationService.coordinate {
            updateNavigationProgress(coordinate: coordinate)
        }
        startNavigationLiveActivity()
    }

    func endNavigation() {
        panel = .directions
        detent = .large
        followMode = .none
        navigationMapOrientation = .compass
        navigationPerspective = .threeD
        showNavigationRouteDetails = false
        navigationProgress = nil
        NavigationLiveActivityManager.shared.end()
        locationService.setNavigating(false)
        if let route = selectedRoute {
            fit(route: route)
        }
    }

    func distanceText(for place: Place) -> String? {
        guard let user = locationService.distanceLocation else { return nil }
        return MapsFormatters.distance(user.distance(from: place.point.location))
    }

    func clearBanner() {
        bannerMessage = nil
    }

    private func reverseGeocode(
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

    private func shouldApplyReverseGeocode(token: Int, assignmentToken: Int?) -> Bool {
        guard !Task.isCancelled, reverseGeocodeGeneration.isCurrent(token) else { return false }
        if let assignmentToken {
            return frequentAssignment != nil && assignmentGeneration.isCurrent(assignmentToken)
        }
        return frequentAssignment == nil
    }

    // A new selection, fragment or search supersedes *all* ways of looking up a place.
    private func cancelSearchWork() {
        searchTask?.cancel()
        searchTask = nil
        suggestionCategoryTask?.cancel()
        suggestionCategoryTask = nil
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

    private func cancelRouteWork(clearResults: Bool) {
        routeTask?.cancel()
        routeTask = nil
        routeAwaitingFix = false
        lastRouteOrigin = nil
        _ = routeGeneration.bump()
        isPlanningRoute = false
        if clearResults {
            routes = []
            routeError = nil
            transitAssistMessage = nil
            showsTransitAssistActions = false
        }
    }

    private func cancelAllWork() {
        cancelSearchWork()
        cancelRouteWork(clearResults: true)
        selectedRouteIndex = 0
        lastRouteDestinationID = nil
        lastRouteMode = nil
        _ = assignmentGeneration.bump()
    }

    private func resumeVisibleQueriesAfterProviderChange() {
        switch panel {
        case .search:
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                updateSearchText(searchText)
            }
        case .results:
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                retrySearch()
            }
        case .directions:
            planRoutes()
        default:
            break
        }
    }

    /// Native MapKit tracking. `UserAnnotation()` and `.userLocation` stay aligned
    /// on mainland China GCJ-02 tiles; a manual WGS-84 camera does not.
    private func applyNativeFollowCamera() {
        mayFitResponse = false
        cameraPosition = .userLocation(
            followsHeading: followMode == .heading,
            fallback: .region(visibleRegion)
        )
    }

    /// Navigation camera. Heading-up follows compass, then GPS course.
    /// The puck is framed in the visible map: lower third when heading-up,
    /// visual center when north-up. Native `.userLocation` cannot apply that offset.
    private func applyNavigationCamera() {
        guard panel == .navigation, followMode != .none else { return }
        guard let coordinate = locationService.coordinate else { return }
        mayFitResponse = false

        let heading: CLLocationDirection
        if navigationMapOrientation == .northUp {
            heading = 0
        } else {
            heading = NavigationHeadingArrow.preferredHeading(
                compass: locationService.headingDegrees,
                course: locationService.courseDegrees
            ) ?? max(mapCameraHeading, 0)
        }

        let distance = NavigationCameraFraming.clampedDistance(navigationCameraDistance)
        navigationCameraDistance = distance
        let framed = NavigationCameraFraming.camera(
            userWGS84: coordinate,
            heading: heading,
            distance: distance,
            is3D: navigationPerspective.is3D,
            mapHeight: mapSize.height,
            topInset: mapTopInset,
            bottomInset: mapBottomInset,
            orientation: navigationMapOrientation
        )
        cameraPosition = .camera(framed)
    }

    /// Frame a selected POI above the sheet. User tracking always uses MapKit's native camera.
    func coordinateVisibleAboveSheet(
        _ coordinate: CLLocationCoordinate2D,
        heading: CLLocationDirection,
        distance: CLLocationDistance,
        pitch: Double
    ) -> CLLocationCoordinate2D {
        let height = max(mapSize.height, 1)
        let visibleTop = max(mapTopInset, 0)
        let visibleBottom = min(height - max(mapBottomInset, 0), height)
        let visibleHeight = max(visibleBottom - visibleTop, 80)
        let visibleCenterY = visibleTop + visibleHeight / 2
        let screenCenterY = height / 2
        let pixelOffset = screenCenterY - visibleCenterY
        guard abs(pixelOffset) > 8 else { return coordinate }

        let pitchFactor = max(cos(pitch * .pi / 180), 0.35)
        let metersPerPixel = (distance / pitchFactor) / (height * 0.9)
        let meters = Double(pixelOffset) * metersPerPixel
        let screenDownBearing = heading + 180
        return Self.coordinate(coordinate, movedMeters: meters, bearingDegrees: screenDownBearing)
    }

    nonisolated static func coordinate(
        _ coordinate: CLLocationCoordinate2D,
        movedMeters: Double,
        bearingDegrees: CLLocationDirection
    ) -> CLLocationCoordinate2D {
        let earthRadius = 6_378_137.0
        let bearing = bearingDegrees * .pi / 180
        let lat1 = coordinate.latitude * .pi / 180
        let lon1 = coordinate.longitude * .pi / 180
        let angular = movedMeters / earthRadius
        let lat2 = asin(sin(lat1) * cos(angular) + cos(lat1) * sin(angular) * cos(bearing))
        let lon2 = lon1 + atan2(
            sin(bearing) * sin(angular) * cos(lat1),
            cos(angular) - sin(lat1) * sin(lat2)
        )
        return CLLocationCoordinate2D(latitude: lat2 * 180 / .pi, longitude: lon2 * 180 / .pi)
    }

    func applyPitch() {
        if panel == .navigation {
            if followMode != .none {
                applyNavigationCamera()
            }
            return
        }
        if followMode != .none {
            applyNativeFollowCamera()
            return
        }
        if panel == .directions, let route = selectedRoute {
            fit(route: route)
            return
        }
        if let place = selectedPlace {
            look(at: place.coordinate, distance: is3D ? 900 : 1200)
            return
        }
        look(at: visibleRegion.center, distance: is3D ? 1100 : 1600)
    }

    private func look(at coordinate: CLLocationCoordinate2D, distance: CLLocationDistance) {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        let pitch: Double = is3D ? 50 : 0
        let framed = coordinateVisibleAboveSheet(coordinate, heading: 0, distance: distance, pitch: pitch)
        cameraPosition = .camera(
            MapCamera(
                centerCoordinate: framed,
                distance: distance,
                heading: 0,
                pitch: pitch
            )
        )
    }

    private func fit(places: [Place]) {
        guard !places.isEmpty else { return }
        if places.count == 1, let place = places.first {
            look(at: place.coordinate, distance: 1400)
            return
        }
        var rect = MKMapRect.null
        for place in places where CLLocationCoordinate2DIsValid(place.coordinate) {
            let point = MKMapPoint(place.coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        guard !rect.isNull else { return }
        cameraPosition = .rect(rect.insetBy(dx: -rect.size.width * 0.25, dy: -rect.size.height * 0.25))
    }

    private func fit(route: PlannedRoute?) {
        guard let route else { return }
        // AMap already flattens the transit segments into the route's coordinates.
        let points = route.coordinates.isEmpty ? route.segments.flatMap(\.coordinates) : route.coordinates
        if points.isEmpty {
            if let destination = selectedPlace {
                // ETA-only routes have no geometry. Frame the destination in MapKit's padded viewport.
                cameraPosition = .region(MKCoordinateRegion(
                    center: destination.coordinate, latitudinalMeters: 1800, longitudinalMeters: 1800
                ))
            }
            return
        }
        var rect = MKMapRect.null
        for point in points where CLLocationCoordinate2DIsValid(point.coordinate) {
            let mapPoint = MKMapPoint(point.coordinate)
            rect = rect.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        guard !rect.isNull else { return }
        let padded = rect.insetBy(dx: -max(rect.size.width * 0.2, 800), dy: -max(rect.size.height * 0.35, 800))
        // MapKit already fits rects to the safe area above the card.
        cameraPosition = .rect(padded)
    }

    private func updateNavigationProgress(coordinate: CLLocationCoordinate2D) {
        guard let route = selectedRoute else { return }
        let progress = NavigationEngine.progress(
            along: route,
            from: coordinate,
            previousStepIndex: navigationStepIndex
        )
        if navigationProgress != progress {
            navigationProgress = progress
        }
        if navigationStepIndex != progress.stepIndex {
            navigationStepIndex = progress.stepIndex
        }
        updateNavigationLiveActivity()
    }

    private func startNavigationLiveActivity() {
        NavigationLiveActivityManager.shared.start(
            destinationName: selectedPlace?.name ?? "目的地",
            transportModeTitle: transportMode.title,
            state: currentLiveActivityState()
        )
    }

    private func updateNavigationLiveActivity() {
        guard panel == .navigation else { return }
        NavigationLiveActivityManager.shared.update(
            destinationName: selectedPlace?.name ?? "目的地",
            transportModeTitle: transportMode.title,
            state: currentLiveActivityState()
        )
    }

    private func currentLiveActivityState() -> NavigationActivityAttributes.ContentState {
        let arrived = navigationProgress?.hasArrived == true
        return NavigationLiveActivityFormatting.contentState(
            instruction: currentNavigationStep?.instruction ?? "沿路线继续前行",
            symbolName: currentNavigationStep?.symbolName ?? "arrow.up",
            distanceToManeuverMeters: navigationProgress?.distanceToManeuverMeters
                ?? currentNavigationStep?.distanceMeters
                ?? 0,
            remainingTimeSeconds: navigationProgress?.remainingDurationSeconds
                ?? selectedRoute?.durationSeconds
                ?? 0,
            remainingDistanceMeters: navigationProgress?.remainingDistanceMeters
                ?? selectedRoute?.distanceMeters
                ?? 0,
            hasArrived: arrived
        )
    }
}
