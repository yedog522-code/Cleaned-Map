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
    // Browsing starts flat in each new window and never overwrites guidance preferences.
    var is3D = false
    var followMode: FollowMode = .none
    var navigationMapOrientation: NavigationMapOrientation = .compass
    var navigationPerspective: NavigationMapPerspective { settings.navigationPerspective }
    var showNavigationRouteDetails = false
    var mapCameraHeading: CLLocationDirection = 0
    var mapCameraPitch: Double = 0
    @ObservationIgnored private var navigationCamera: MapCamera?
    var panel: AppPanel = .home
    var detent: SheetDetent = .collapsed

    private(set) var searchText = ""
    private(set) var isCompleting = false
    private(set) var searchError: String?
    private(set) var suggestions: [SearchSuggestion] = []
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
    @ObservationIgnored private var navigationEngine: NavigationEngine?
    @ObservationIgnored private var lastMatchedPoint: GeoPoint?
    private(set) var isNavigationOverview = false
    private(set) var tripStart: GeoPoint?
    private(set) var overviewRoutes: [NavigationOverviewRoute] = []
    var showTrafficOnly = false
    private(set) var isRerouting = false
    private(set) var rerouteUnavailable = false
    var rerouteStatus: String? {
        if isRerouting { return "正在重新规划…" }
        if rerouteUnavailable { return "暂时无法重新规划" }
        return nil
    }
    private(set) var motionHeading: CLLocationDirection?
    @ObservationIgnored private var drivingHeading = DrivingHeading()
    @ObservationIgnored private var deviation = OffRouteDetector()
    @ObservationIgnored private var navigationRequest: Task<Void, Never>?
    @ObservationIgnored private var navigationGeneration = RequestGeneration()
    @ObservationIgnored private var overviewAnchor: GeoPoint?
    @ObservationIgnored private var overviewEngines: [Int: NavigationEngine] = [:]
    @ObservationIgnored private var overviewManuallyMoved = false
    @ObservationIgnored private var lastAlternativesOrigin: GeoPoint?
    @ObservationIgnored private var nextAlternativesRequest = Date.distantPast
    @ObservationIgnored private var etaTask: Task<Void, Never>?
    @ObservationIgnored private var nextETARequest = Date.distantPast
    @ObservationIgnored private var trafficEstimate: DrivingETA?
    @ObservationIgnored private var returnTask: Task<Void, Never>?
    @ObservationIgnored private var releasedAt: ContinuousClock.Instant?
    @ObservationIgnored private var returnTiming: NavigationReturnTiming?
    @ObservationIgnored private var returningUntil: ContinuousClock.Instant?
    @ObservationIgnored private var gestureStartCenter: GeoPoint?
    @ObservationIgnored private var touchingMap = false
    @ObservationIgnored private var gesturePanned = false
    @ObservationIgnored private var gesturePinched = false
    @ObservationIgnored private var applyCenteredZoomAfterGesture = false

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
    private enum RouteTrigger { case request, firstFix, movement }
    @ObservationIgnored private var routeTrigger: RouteTrigger = .request
    @ObservationIgnored private var routeRefreshAnchor: CLLocationCoordinate2D?
    private var lastRouteDestinationID: String?
    private var lastRouteMode: TransportMode?
    @ObservationIgnored private var headingCameraTask: Task<Void, Never>?
    @ObservationIgnored private var navigationCameraDistance = NavigationCameraFraming.defaultDistance
    @ObservationIgnored private var autoZoom = NavigationAutoZoom()
    @ObservationIgnored private var gestureStartDistance: CLLocationDistance?
    @ObservationIgnored private var zoomDeadline: ContinuousClock.Instant?
    private var manualZoomForTrip = false
    private let usesInjectedProvider: Bool
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var activeCategory: PlaceCategory?
    private var routeTask: Task<Void, Never>?
    private var reverseGeocodeTask: Task<Void, Never>?
    private var searchGeneration = RequestGeneration()
    private var routeGeneration = RequestGeneration()
    private var reverseGeocodeGeneration = RequestGeneration()
    private var assignmentGeneration = RequestGeneration()
    @ObservationIgnored private var categoryBackfillTask: Task<Void, Never>?
    @ObservationIgnored private var categoryBackfillNeedsRerun = false
    @ObservationIgnored private var suggestionCategoryTask: Task<Void, Never>?
    @ObservationIgnored private var nextSuggestionCategoryIndex = 0
    @ObservationIgnored private var suggestionCategoryCache: [SuggestionKey: (category: String?, categoryCode: String)] = [:]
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
        self.locationService.onHeadingUpdate = { [weak self] in self?.scheduleHeadingCamera() }
        self.locationService.onFixFailure = { [weak self] in self?.handleFixFailure() }
    }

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

    // The matcher looks ahead by up to 28 m. Each step's point is its
    // endpoint, so keep the instruction paired with that endpoint until crossed.
    var navigationInstructionIndex: Int {
        guard navigationProgress?.distanceToAnnouncedTurnMeters != nil else { return navigationStepIndex }
        return max(0, navigationStepIndex - 1)
    }

    var currentNavigationStep: RouteStep? {
        let index = navigationInstructionIndex
        guard let route = selectedRoute, route.steps.indices.contains(index) else { return nil }
        return route.steps[index]
    }

    var navigationHeading: CLLocationDirection? {
        motionHeading ?? NavigationHeadingArrow.preferredHeading(
            compass: locationService.headingDegrees, course: locationService.courseDegrees
        )
    }

    var showsRoadTraffic: Bool {
        visualStyle != .transit || (transportMode == .driving && (panel == .directions || panel == .navigation))
    }

    var uses3DElevation: Bool {
        panel == .navigation ? !isNavigationOverview && navigationPerspective.is3D : is3D
    }

    var mapStyle: MapStyle {
        let elevation: MapStyle.Elevation = uses3DElevation ? .realistic : .flat
        switch visualStyle {
        case .standard:
            return .standard(elevation: elevation, pointsOfInterest: .all, showsTraffic: showsRoadTraffic)
        case .driving:
            return .standard(elevation: elevation, emphasis: .muted, pointsOfInterest: .all, showsTraffic: true)
        case .transit:
            return .standard(
                elevation: elevation,
                pointsOfInterest: .including([.publicTransport, .parking, .airport, .hospital]),
                showsTraffic: showsRoadTraffic
            )
        case .satellite:
            return .hybrid(elevation: elevation, pointsOfInterest: .all, showsTraffic: showsRoadTraffic)
        }
    }

    func onAppear() {
        locationService.requestIfNeeded()
        NavigationLiveActivityManager.shared.endStaleActivities()
        if !didApplyInitialLocation { applyPitch() }
        scheduleCategoryBackfill()
    }

    func setBackgrounded(_ backgrounded: Bool) {
        guard backgrounded != locationService.isBackgrounded else { return }
        locationService.setBackgrounded(backgrounded)
        if backgrounded {
            cancelHeadingCamera()
            cancelAutoReturn()
            touchingMap = false
            gestureStartCenter = nil
            gestureStartDistance = nil
            gesturePanned = false
            gesturePinched = false
            applyCenteredZoomAfterGesture = false
            zoomDeadline = nil
            categoryBackfillTask?.cancel()
            categoryBackfillTask = nil
            // Keep explicit searches and directions alive. A pending fragment
            // can be reissued from the current text when the scene is active.
            if panel == .search, isCompleting {
                searchTask?.cancel()
                searchTask = nil
            }
            suggestionCategoryTask?.cancel()
        } else {
            if panel != .navigation { scheduleCategoryBackfill() }
            if panel == .search {
                if isCompleting {
                    scheduleAutocomplete()
                } else if suggestionCategoryTask != nil {
                    resolveSuggestionCategories(token: searchGeneration.value)
                }
            }
            if panel == .navigation {
                applyNavigationCamera(refreshZoom: true)
                scheduleAutoReturn()
            }
        }
    }

    private func handleFixFailure() {
        if routeAwaitingFix, panel == .directions {
            routeError = "暂时无法获取当前位置，请检查定位信号后重试。定位恢复后将自动规划路线。"
        }
        if pendingRecenter || pendingFrequentCurrentLocation {
            bannerMessage = "暂时无法获取当前位置，请检查定位信号后重试。"
            pendingRecenter = false
            pendingFrequentCurrentLocation = false
            followMode = .none
        }
    }

    private func refreshProvider() {
        cancelNavigationRequest()
        cancelETA()
        cancelSearchWork()
        cancelRouteWork(clearResults: panel == .directions)
        if !usesInjectedProvider {
            provider = MapProviderRegistry.provider(for: settings.dataSource, settings: settings)
        }
        categoryBackfillTask?.cancel()
        categoryBackfillTask = nil
        library.resetCategoryLookupSession()
        suggestionCategoryCache.removeAll()
        scheduleCategoryBackfill()
        resumeVisibleQueriesAfterProviderChange()
    }

    func setAMapKey(_ key: String) {
        settings.setAMapKey(key)
        if settings.dataSource == .amap ||
            (panel == .directions && (transportMode == .transit || isPlanningRoute || routeError != nil)) {
            refreshProvider()
        }
        bannerMessage = settings.hasAMapKey ? "高德 Key 已保存到本机" : "已清除高德 Key"
    }

    func setDataSource(_ source: MapDataSource) {
        settings.dataSource = source
        refreshProvider()
        if source == .amap && !settings.isRestoringAMapKey && !settings.hasAMapKey {
            bannerMessage = MapDataError.missingAMapKey.errorDescription
        } else {
            bannerMessage = "已切换到\(source.title)"
        }
    }

    private func handleLocationUpdate() {
        guard let coordinate = locationService.coordinate else {
            guard !locationService.isAuthorized else { return }
            if pendingRecenter || pendingFrequentCurrentLocation || panel == .navigation {
                bannerMessage = "定位权限未开启，请在系统设置中允许「地图」使用位置。"
            }
            pendingRecenter = false
            pendingFrequentCurrentLocation = false
            followMode = .none
            if cameraPosition.followsUserLocation { cameraPosition = .region(visibleRegion) }
            if panel == .navigation {
                stopNavigation()
                panel = .directions
                detent = .large
            }
            if panel == .directions { planRoutes() }
            return
        }
        if panel == .directions, !isPlanningRoute {
            if routeAwaitingFix {
                planRoutes(trigger: .firstFix)
            } else if shouldRefreshRoute(at: coordinate) {
                planRoutes(trigger: .movement)
            }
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
            if transportMode == .driving, let fix = locationService.location {
                motionHeading = drivingHeading.update(fix, compass: locationService.headingDegrees)
            }
            updateNavigationProgress(coordinate: coordinate)
            checkForDeviation()
            refreshDrivingETA()
            if isNavigationOverview { updateOverviewIfNeeded(coordinate) }
            scheduleAutoReturn()
            updateNavigationLiveActivity()
            if followMode != .none {
                applyNavigationCamera(refreshZoom: true)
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
        if isNavigationOverview {
            fitOverview()
            return
        }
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
            resumeNavigationFollow(animation: 0.65)
            return
        }
        recenterOnUser()
    }

    func setNavigationMapOrientation(_ orientation: NavigationMapOrientation) {
        navigationMapOrientation = orientation
        guard panel == .navigation else { return }
        guard !isNavigationOverview else { return }
        cancelAutoReturn()
        followMode = orientation == .compass ? .heading : .follow
        zoomDeadline = nil
        applyNavigationCamera()
    }

    func setNavigationPerspective(_ perspective: NavigationMapPerspective) {
        settings.navigationPerspective = perspective
        guard panel == .navigation, !isNavigationOverview else { return }
        zoomDeadline = nil
        if followMode != .none {
            applyNavigationCamera()
        } else {
            mapCameraPitch = NavigationArrowPerspective.clampedPitch(perspective.pitch)
            if var camera = cameraPosition.camera ?? navigationCamera {
                camera.pitch = perspective.pitch
                cameraPosition = .camera(camera)
            }
        }
    }

    var navigationAutoZoomEnabled: Bool {
        transportMode != .transit && settings.navigationAutoZoom && !manualZoomForTrip
    }

    func setNavigationAutoZoom(_ enabled: Bool) {
        guard panel == .navigation, transportMode != .transit else { return }
        settings.navigationAutoZoom = enabled
        manualZoomForTrip = false
        autoZoom = NavigationAutoZoom()
        if !enabled, let zoomDeadline, zoomDeadline > .now, let camera = navigationCamera {
            navigationCameraDistance = NavigationCameraFraming.clampedDistance(camera.distance)
        }
        zoomDeadline = nil
        applyNavigationCamera(refreshZoom: enabled)
    }

    func updateMapCamera(_ camera: MapCamera, positionedByUser: Bool = false) {
        if panel == .navigation, !locationService.isBackgrounded {
            // Capture the displayed scale once. Intermediate frames of a native
            // camera animation must never become the next requested distance.
            if positionedByUser, gestureStartDistance == nil {
                // Measure from the camera MapKit is showing. Programmatic framing
                // can leave `navigationCamera` behind after a pan or recenter.
                let displayed = cameraPosition.camera ?? navigationCamera
                gestureStartDistance = displayed?.distance ?? navigationCameraDistance
                gestureStartCenter = displayed.map { GeoPoint($0.centerCoordinate) }
                if isNavigationOverview { overviewManuallyMoved = true }
                cancelAutoReturn()
                cancelHeadingCamera()
                zoomDeadline = nil
            }
            navigationCamera = camera
            updateMapCameraPitch(camera.pitch)
        }
        updateMapCameraHeading(camera.heading)
    }

    func finishMapCameraChange(_ camera: MapCamera, positionedByUser: Bool) {
        guard positionedByUser || gestureStartDistance != nil else { return }
        guard panel == .navigation else {
            userDidPanMap()
            return
        }
        guard !locationService.isBackgrounded else { return }
        let start = gestureStartDistance ?? navigationCameraDistance
        let center = gestureStartCenter ?? cameraPosition.camera.map { GeoPoint($0.centerCoordinate) }
        let moved = center?.distance(to: GeoPoint(camera.centerCoordinate)) ?? .infinity
        gestureStartCenter = nil
        gestureStartDistance = nil
        zoomDeadline = nil
        navigationCamera = camera
        defer {
            // Keep pan/pinch flags while fingers are still down. MapKit can end
            // a camera change before SwiftUI reports the gesture as finished.
            if !touchingMap {
                gesturePanned = false
                gesturePinched = false
            }
        }
        guard !isNavigationOverview else {
            overviewManuallyMoved = true
            return
        }
        // A pitched pan changes MapKit's reported distance. Only a genuine
        // pinch or centered zoom keeps follow, and a pan never re-centers on release.
        let zoomed = abs(camera.distance - start) > start * 0.05
        let panWithoutPinch = gesturePanned && !gesturePinched
        if transportMode != .transit, zoomed, !panWithoutPinch {
            navigationCameraDistance = NavigationCameraFraming.clampedDistance(camera.distance)
            manualZoomForTrip = true
            if !gesturePanned, moved < max(3, start * 0.01), followMode != .none {
                if touchingMap {
                    applyCenteredZoomAfterGesture = true
                } else {
                    applyNavigationCamera()
                }
                return
            }
        }
        userDidPanMap()
    }

    func updateMapCameraPitch(_ pitch: Double) {
        guard pitch.isFinite else { return }
        let clamped = NavigationArrowPerspective.clampedPitch(pitch)
        if clamped == 0 {
            if mapCameraPitch != 0 { mapCameraPitch = 0 }
            return
        }
        guard abs(clamped - mapCameraPitch) > 0.05 else { return }
        mapCameraPitch = clamped
    }

    func updateMapCameraHeading(_ heading: CLLocationDirection) {
        guard heading.isFinite, heading >= 0 else { return }
        let delta = NavigationHeadingArrow.rotationDegrees(userHeading: heading, mapHeading: mapCameraHeading)
        guard min(delta, 360 - delta) > 0.5 else { return }
        mapCameraHeading = heading
    }

    func userDidPanMap() {
        cancelHeadingCamera()
        gestureStartDistance = nil
        applyCenteredZoomAfterGesture = false
        // A concurrent drag callback must not erase a pinch recorded for this gesture.
        if !touchingMap { gesturePinched = false }
        zoomDeadline = nil
        // MapKit already moved the camera. Never restore an earlier visible region here.
        mayFitResponse = false
        didApplyInitialLocation = true
        pendingRecenter = false
        searchAwaitingFirstFix = false
        if followMode != .none { followMode = .none }
        cancelAutoReturn()
        scheduleAutoReturn()
    }

    // A stationary finger during a long drag need not generate camera callbacks.
    func mapGestureChanged(active: Bool, panned: Bool, pinched: Bool = false) {
        guard panel == .navigation else { return }
        if active {
            if !touchingMap {
                gesturePanned = false
                gesturePinched = false
                applyCenteredZoomAfterGesture = false
            }
            touchingMap = true
            gesturePanned = gesturePanned || panned
            gesturePinched = gesturePinched || pinched
            // MapKit's positionedByUser flag can lag the first drag frame.
            if panned { followMode = .none }
            cancelAutoReturn()
            cancelHeadingCamera()
            zoomDeadline = nil
            if isNavigationOverview { overviewManuallyMoved = true }
        } else {
            touchingMap = false
            if gestureStartDistance == nil {
                gesturePanned = false
                gesturePinched = false
                if applyCenteredZoomAfterGesture {
                    applyCenteredZoomAfterGesture = false
                    applyNavigationCamera()
                }
            }
            scheduleAutoReturn()
        }
    }

    private func cancelAutoReturn() {
        returnTask?.cancel()
        returnTask = nil
        returnTiming = nil
        releasedAt = nil
        returningUntil = nil
    }

    private func scheduleAutoReturn() {
        guard panel == .navigation, followMode == .none, !isNavigationOverview,
              !touchingMap, gestureStartDistance == nil, !locationService.isBackgrounded else { return }
        let timing = NavigationReturnTiming.policy(mode: transportMode, speed: locationService.location?.speed ?? 0,
                                                   progress: navigationProgress)
        guard timing != returnTiming else { return }
        // A change in road speed or approaching a turn can shorten the delay.
        // Always measure from release, never from the latest GPS tick.
        let start = releasedAt ?? .now
        releasedAt = start
        returnTiming = timing
        returnTask?.cancel()
        returnTask = Task { [weak self] in
            do { try await Task.sleep(until: start + .seconds(timing.wait), clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, let self, self.panel == .navigation, !self.isNavigationOverview,
                  !self.touchingMap, self.gestureStartDistance == nil, self.followMode == .none,
                  !self.locationService.isBackgrounded else { return }
            self.resumeNavigationFollow(animation: timing.animation)
        }
    }

    private func resumeNavigationFollow(animation: TimeInterval) {
        cancelAutoReturn()
        if isNavigationOverview && !isRerouting { cancelNavigationRequest() }
        isNavigationOverview = false
        showTrafficOnly = false
        overviewRoutes = []
        overviewEngines.removeAll()
        overviewAnchor = nil
        gestureStartDistance = nil
        gestureStartCenter = nil
        gesturePanned = false
        gesturePinched = false
        applyCenteredZoomAfterGesture = false
        followMode = navigationMapOrientation == .compass ? .heading : .follow
        returningUntil = .now + .seconds(animation)
        zoomDeadline = nil
        applyNavigationCamera(refreshZoom: true)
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
        stopNavigation()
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
        pendingRecenter = false
    }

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

    private func scheduleAutocomplete() {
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
                if MapDataError.shouldPauseLookups(error) { self.searchAwaitingFirstFix = false }
                self.searchError = MapDataError.searchFailure(error).errorDescription
            }
        }
    }

    private func canApplySearch(_ token: Int, in expectedPanel: AppPanel) -> Bool {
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

    private func scheduleCategoryBackfill() {
        guard !locationService.isBackgrounded else { return }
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

    private struct SuggestionKey: Hashable {
        let title: String
        let subtitle: String
        let point: GeoPoint?
        let poiID: String?

        init(_ suggestion: SearchSuggestion) {
            title = suggestion.title
            subtitle = suggestion.subtitle
            point = suggestion.point
            poiID = suggestion.poiId
        }

        var canCache: Bool { point != nil || poiID != nil || !subtitle.isEmpty }
    }

    private func applyingCachedSuggestionCategory(_ suggestion: SearchSuggestion) -> SearchSuggestion {
        guard !POIIconResolver.isStructuredCategoryCode(suggestion.categoryCode),
              let cached = suggestionCategoryCache[SuggestionKey(suggestion)] else { return suggestion }
        var resolved = suggestion
        resolved.category = cached.category
        resolved.categoryCode = cached.categoryCode
        return resolved
    }

    private func resolveSuggestionCategories(token: Int) {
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
        guard let coordinate = locationService.freshCoordinate else {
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
        scheduleCategoryBackfill()
    }

    func toggleFavorite(_ place: Place) {
        library.toggleFavorite(place)
        scheduleCategoryBackfill()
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
        stopNavigation()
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
        planRoutes(trigger: .request)
    }

    private func shouldRefreshRoute(at coordinate: CLLocationCoordinate2D) -> Bool {
        guard let routeRefreshAnchor else { return false }
        return GeoPoint(routeRefreshAnchor).distance(to: GeoPoint(coordinate)) > 45
    }

    private func planRoutes(trigger: RouteTrigger) {
        if panel == .navigation {
            stopNavigation()
            panel = .directions
        }
        guard panel == .directions, let destination = selectedPlace else { return }
        cancelRouteWork(clearResults: true)
        routeTrigger = trigger
        // Automatic retries inherit any pan or recenter since the original request.
        if trigger == .request { mayFitResponse = true }
        let token = routeGeneration.value
        let mode = transportMode
        detent = .large

        // The visible region is often centered on the destination. It isn't a route origin.
        guard let origin = locationService.freshCoordinate else {
            // A later grant can resume planning, but only from a fresh fix.
            routeAwaitingFix = true
            routeError = !locationService.isDenied ? "正在获取当前位置，定位后将自动规划路线。" : "请在系统设置中允许「地图」使用位置。"
            showsTransitAssistActions = mode == .transit
            if !locationService.isDenied { locationService.requestFreshFix() }
            return
        }

        // Recheck permission and keep continuous updates running for origin changes.
        locationService.requestFreshFix()
        guard routeGeneration.isCurrent(token) else { return }
        routeRefreshAnchor = origin
        isPlanningRoute = true
        routeTask = Task { [weak self] in
            guard let self else { return }
            if mode == .transit { await self.settings.waitForAMapKey() }
            guard self.shouldApplyRouteResult(token: token, mode: mode, destinationID: destination.id) else { return }
            let useAMapTransit = mode == .transit && self.settings.dataSource == .appleMapKit && self.settings.hasAMapKey
            let planner = useAMapTransit ? self.amapTransitProvider : self.provider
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
                    after: error,
                    origin: origin,
                    destination: destination,
                    mode: mode,
                    token: token
                )
                guard !fallback.succeeded,
                      self.shouldApplyRouteResult(token: token, mode: mode, destinationID: destination.id) else { return }
                self.isPlanningRoute = false
                // Movement must not immediately replay a paused request or its fallback.
                if MapDataError.shouldPauseLookups(fallback.error ?? error) { self.routeRefreshAnchor = nil }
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
        let failure = amapFallbackError ?? error
        let usingAMap = amapFallbackError != nil || dataSource == .amap || (mode == .transit && hasAMapKey)
        if let providerError = failure as? MapDataError {
            switch providerError {
            case .missingAMapKey, .amap, .amapRateLimited, .network:
                return providerError.localizedDescription
            default: break
            }
        }
        if MapDataError.isOffline(failure) {
            return "当前网络不可用，请联网后重试。"
        }
        if (failure as NSError).domain == NSURLErrorDomain {
            return "暂时无法规划路线，请检查网络后重试。"
        }
        if mode == .transit && !usingAMap {
            return "暂时无法获取公交预计时间。可在 Apple 地图中查看，或填写高德 Key 获取换乘方案。"
        }
        if usingAMap {
            if mode == .transit { return "高德暂时无法规划公交路线，请稍后重试或在 Apple 地图中查看。" }
            if case .noResults = failure as? MapDataError {
                return "高德未找到可用路线，请检查起终点或更换出行方式。"
            }
            return "高德暂时无法规划路线，请稍后重试或更换出行方式。"
        }
        if let mapError = failure as? MKError, mapError.code == .loadingThrottled {
            return "Apple 地图路线请求过于频繁，请稍后重试。"
        }
        if case .noResults = failure as? MapDataError {
            return "Apple 地图未找到可用路线，请检查起终点或更换出行方式。"
        }
        if isDirectionsUnavailable(failure) {
            if !hasAMapKey && CoordinateTransform.isInChina(origin) {
                return "当前地区 Apple 地图无法规划路线。可在设置中填写高德 Key 后重试。"
            }
            return "Apple 地图未找到可用路线，请检查起终点或更换出行方式。"
        }
        return "暂时无法规划路线，请检查网络或更换出行方式后重试。"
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
        if let current = locationService.freshCoordinate, shouldRefreshRoute(at: current) {
            // A slow network can let the user move another 45 m on every request.
            // Allow one catch-up, then show its result until the next 45 m of travel.
            if routeTrigger != .movement, !locationService.isBackgrounded {
                planRoutes(trigger: .movement)
                return
            }
            routeRefreshAnchor = current
        }
        if mayFitResponse {
            followMode = .none
            fit(route: selectedRoute ?? routes.first)
        }
        refreshDrivingETA()
    }

    private func fallbackToAMapIfNeeded(
        after failure: Error,
        origin: CLLocationCoordinate2D,
        destination: Place,
        mode: TransportMode,
        token: Int
    ) async -> (succeeded: Bool, error: Error?) {
        guard !MapDataError.isOffline(failure),
              !(failure is CancellationError),
              mode != .transit,
              settings.dataSource == .appleMapKit,
              CoordinateTransform.isInChina(origin) else { return (false, nil) }
        await settings.waitForAMapKey()
        guard shouldApplyRouteResult(token: token, mode: mode, destinationID: destination.id),
              settings.hasAMapKey else { return (false, nil) }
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
        guard panel == .directions, routes.indices.contains(index) else { return }
        cancelETA()
        selectedRouteIndex = index
        fit(route: routes[index])
        refreshDrivingETA()
    }

    func startNavigation() {
        guard panel == .directions, !isPlanningRoute, let route = selectedRoute, !route.isETAOnly else { return }
        guard !locationService.isDenied, locationService.freshCoordinate != nil else {
            planRoutes()
            return
        }
        navigationEngine = NavigationEngine(route: route)
        tripStart = NavigationEngine.routeGeometry(route).first ?? locationService.coordinate.map(GeoPoint.init)
        lastAlternativesOrigin = locationService.coordinate.map(GeoPoint.init)
        nextAlternativesRequest = .distantPast
        panel = .navigation
        detent = .collapsed
        searchResults = selectedPlace.map { [$0] } ?? []
        navigationStepIndex = 0
        navigationProgress = nil
        navigationMapOrientation = .compass
        showNavigationRouteDetails = false
        followMode = .heading
        navigationCameraDistance = NavigationCameraFraming.defaultDistance
        locationService.setNavigating(true, walking: transportMode == .walking)
        if let coordinate = locationService.coordinate {
            updateNavigationProgress(coordinate: coordinate)
        }
        applyNavigationCamera(refreshZoom: true, initial: true)
        startNavigationLiveActivity()
        refreshDrivingETA()
    }

    func endNavigation() {
        guard panel == .navigation else { return }
        stopNavigation()
        panel = .directions
        detent = .large
        if let route = selectedRoute { fit(route: route) }
    }

    private func stopNavigation() {
        guard panel == .navigation else { return }
        cancelNavigationRequest()
        cancelAutoReturn()
        cancelETA()
        touchingMap = false
        gesturePanned = false
        gesturePinched = false
        applyCenteredZoomAfterGesture = false
        gestureStartCenter = nil
        deviation = OffRouteDetector()
        rerouteUnavailable = false
        drivingHeading = DrivingHeading()
        motionHeading = nil
        isNavigationOverview = false
        overviewRoutes = []
        overviewEngines.removeAll()
        overviewAnchor = nil
        tripStart = nil
        showTrafficOnly = false
        followMode = .none
        navigationMapOrientation = .compass
        showNavigationRouteDetails = false
        navigationStepIndex = 0
        navigationProgress = nil
        navigationCamera = nil
        navigationEngine = nil
        lastMatchedPoint = nil
        autoZoom = NavigationAutoZoom()
        manualZoomForTrip = false
        gestureStartDistance = nil
        zoomDeadline = nil
        mapCameraPitch = 0
        cancelHeadingCamera()
        NavigationLiveActivityManager.shared.end()
        locationService.setNavigating(false)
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

    private func cancelRouteWork(clearResults: Bool) {
        cancelETA()
        routeTask?.cancel()
        routeTask = nil
        routeAwaitingFix = false
        routeRefreshAnchor = nil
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

    /// Only compass events are coalesced. GPS, recenter and mode changes apply immediately.
    private func scheduleHeadingCamera() {
        guard panel == .navigation, followMode == .heading, navigationMapOrientation == .compass,
              headingCameraTask == nil else { return }
        headingCameraTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.headingCameraTask = nil
            self.applyNavigationCamera()
        }
    }

    private func cancelHeadingCamera() {
        headingCameraTask?.cancel()
        headingCameraTask = nil
    }

    /// Navigation camera. Heading-up shares the puck’s motion-aware heading.
    /// The puck is framed in the visible map: lower third when heading-up,
    /// visual center when north-up. Native `.userLocation` cannot apply that offset.
    private func applyNavigationCamera(refreshZoom: Bool = false, initial: Bool = false) {
        cancelHeadingCamera()
        guard panel == .navigation, followMode != .none, !isNavigationOverview,
              !locationService.isBackgrounded, !touchingMap, gestureStartDistance == nil else { return }
        guard let coordinate = locationService.coordinate else { return }
        mayFitResponse = false

        if refreshZoom, navigationAutoZoomEnabled,
           let fix = locationService.location, LocationService.isUsable(fix),
           let progress = navigationProgress,
           let target = autoZoom.target(mode: transportMode, fix: fix, progress: progress, current: navigationCameraDistance) {
            if !initial {
                zoomDeadline = .now + .seconds(target < navigationCameraDistance ? 0.8 : 2.0)
            }
            navigationCameraDistance = target
        }

        let heading: CLLocationDirection
        if navigationMapOrientation == .northUp {
            heading = 0
        } else {
            heading = navigationHeading ?? max(mapCameraHeading, 0)
        }

        let distance = NavigationCameraFraming.clampedDistance(navigationCameraDistance)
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
        navigationCamera = framed
        guard cameraPosition.camera != framed else { return }
        updateMapCameraPitch(framed.pitch)
        // GPS and compass updates can arrive mid-zoom. Keep the original
        // deadline so a stream of heading callbacks cannot prolong it.
        if let returningUntil, returningUntil > .now {
            zoomDeadline = nil
            let remaining = ContinuousClock.now.duration(to: returningUntil)
            withAnimation(.easeInOut(duration: max(0, remaining / .seconds(1)))) {
                cameraPosition = .camera(framed)
            }
        } else if let zoomDeadline, zoomDeadline > .now {
            let remaining = ContinuousClock.now.duration(to: zoomDeadline)
            withAnimation(.linear(duration: max(0, remaining / .seconds(1)))) {
                cameraPosition = .camera(framed)
            }
        } else {
            zoomDeadline = nil
            cameraPosition = .camera(framed)
        }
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
        guard let navigationEngine else { return }
        // Course, zoom and ETA may change while the coordinate is identical.
        // Only skip the geometry match, never the camera or activity update.
        let point = GeoPoint(coordinate)
        guard point != lastMatchedPoint else { return }
        lastMatchedPoint = point
        var progress = navigationEngine.progress(
            from: coordinate,
            previousStepIndex: navigationStepIndex
        )
        if let trafficEstimate, !progress.hasArrived, !progress.isOffRoute {
            progress.remainingDurationSeconds = trafficEstimate.duration
                * min(1, progress.remainingDistanceMeters / trafficEstimate.distance)
        }
        if navigationProgress != progress {
            navigationProgress = progress
        }
        if navigationStepIndex != progress.stepIndex {
            navigationStepIndex = progress.stepIndex
        }
    }

    private func startNavigationLiveActivity() {
        NavigationLiveActivityManager.shared.start(
            destinationName: selectedPlace?.name ?? "目的地",
            transportModeTitle: transportMode.title,
            state: currentLiveActivityState()
        )
    }

    private func updateNavigationLiveActivity(force: Bool = false) {
        guard panel == .navigation else { return }
        NavigationLiveActivityManager.shared.update(
            destinationName: selectedPlace?.name ?? "目的地",
            transportModeTitle: transportMode.title,
            state: currentLiveActivityState(),
            force: force
        )
    }

    private func currentLiveActivityState() -> NavigationActivityAttributes.ContentState {
        let arrived = navigationProgress?.hasArrived == true
        if let rerouteStatus, !arrived {
            // Never present a stale turn or a misleading "0 m" during a detour.
            return NavigationActivityAttributes.ContentState(
                maneuverInstruction: "偏离路线，\(rerouteStatus)",
                maneuverSymbolName: "arrow.triangle.turn.up.right.diamond",
                distanceToManeuverMeters: -1, remainingTimeSeconds: -1,
                remainingDistanceMeters: -1, etaText: "—", hasArrived: false
            )
        }
        return NavigationLiveActivityFormatting.contentState(
            instruction: currentNavigationStep?.instruction ?? "沿路线继续前行",
            symbolName: currentNavigationStep?.symbolName ?? "arrow.up",
            distanceToManeuverMeters: navigationProgress?.nextTurnMeters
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

// MARK: - Live guidance requests

extension MapSession {
    private func cancelETA() {
        etaTask?.cancel()
        etaTask = nil
        trafficEstimate = nil
        nextETARequest = .distantPast
    }

    /// The ETA endpoint can't be pinned to a user-selected alternative.
    /// Only calibrate the preferred Apple route, and only when distance agrees.
    private func refreshDrivingETA() {
        guard transportMode == .driving, panel == .directions || panel == .navigation,
              !isRerouting, !locationService.isBackgrounded, !isPlanningRoute,
              let route = selectedRoute, route.isPreferredAppleRoute, route.source == .appleMapKit,
              let apple = provider as? DrivingETAProvider, let destination = selectedPlace,
              let origin = locationService.freshCoordinate, etaTask == nil, Date() >= nextETARequest,
              navigationProgress?.hasArrived != true, navigationProgress?.isOffRoute != true else { return }
        let meters = navigationProgress?.remainingDistanceMeters ?? route.distanceMeters
        guard meters > 0 else { return }
        nextETARequest = Date().addingTimeInterval(120)
        etaTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.etaTask = nil } }
            guard !Task.isCancelled,
                  let estimate = try? await apple.drivingETA(from: origin, to: destination),
                  !Task.isCancelled, let self, self.selectedRoute?.id == route.id,
                  self.selectedPlace?.id == destination.id, estimate.matches(meters) else { return }
            if self.panel == .directions {
                self.routes[self.selectedRouteIndex].durationSeconds = estimate.duration
            } else if self.panel == .navigation, !self.isRerouting,
                      let current = self.locationService.coordinate {
                self.trafficEstimate = DrivingETA(distance: meters, duration: estimate.duration)
                self.lastMatchedPoint = nil
                self.updateNavigationProgress(coordinate: current)
                self.updateNavigationLiveActivity()
            }
        }
    }

    private func checkForDeviation() {
        guard transportMode == .driving, let fix = locationService.location,
              let progress = navigationProgress else { return }
        if !progress.isOffRoute || progress.hasArrived {
            rerouteUnavailable = false
            if isRerouting { cancelNavigationRequest() }
        }
        guard !isRerouting else { return }
        guard deviation.shouldReplan(fix: fix, progress: progress) else { return }
        requestNavigationRoutes(from: fix.coordinate, rerouting: true)
    }

    private func cancelNavigationRequest() {
        _ = navigationGeneration.bump()
        navigationRequest?.cancel()
        navigationRequest = nil
        isRerouting = false
    }

    /// Unlike planRoutes(), this keeps the trip, camera preferences, location
    /// stream and ActivityKit session alive until a usable replacement is ready.
    private func requestNavigationRoutes(from origin: CLLocationCoordinate2D, rerouting: Bool) {
        guard panel == .navigation, let destination = selectedPlace, transportMode == .driving else { return }
        cancelNavigationRequest()
        let token = navigationGeneration.value
        let fallback = selectedRoute?.source == .amap && provider.source == .appleMapKit
        let planner = fallback ? amapTransitProvider : provider
        isRerouting = rerouting
        nextAlternativesRequest = Date().addingTimeInterval(60)
        if rerouting {
            rerouteUnavailable = false
            cancelETA()
            updateNavigationLiveActivity()
        }
        navigationRequest = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result: Result<[PlannedRoute], Error>
            do {
                let routes = try await planner.routes(from: origin, to: destination, mode: .driving)
                let valid = routes.filter {
                    !$0.isETAOnly && $0.mode == .driving && NavigationEngine.routeGeometry($0).count >= 2
                }
                guard !valid.isEmpty else { throw MapDataError.noResults }
                result = .success(valid)
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled, self.navigationGeneration.isCurrent(token),
                  self.panel == .navigation, self.transportMode == .driving,
                  self.selectedPlace?.id == destination.id else { return }
            self.navigationRequest = nil
            self.isRerouting = false
            switch result {
            case .success(var planned):
                if fallback {
                    for index in planned.indices { planned[index].sourceLabel = "路线由高德提供" }
                }
                self.lastAlternativesOrigin = GeoPoint(origin)
                if rerouting {
                    self.routeRefreshAnchor = origin
                    let index = RerouteCandidateSelection.index(
                        in: planned,
                        heading: self.motionHeading
                    )
                    self.activateNavigationRoute(index, in: planned)
                } else if self.isNavigationOverview {
                    self.replaceOverviewAlternatives(planned)
                }
            case .failure(let error):
                if MapDataError.shouldPauseLookups(error) {
                    self.nextAlternativesRequest = Date().addingTimeInterval(300)
                    self.deviation.pause(until: self.nextAlternativesRequest)
                }
                if rerouting {
                    self.rerouteUnavailable = true
                    self.updateNavigationLiveActivity(force: true)
                }
            }
        }
    }

    private func activateNavigationRoute(_ index: Int, in planned: [PlannedRoute]) {
        guard planned.indices.contains(index), let current = locationService.coordinate else { return }
        cancelNavigationRequest()
        cancelETA()
        deviation.resetSamples()
        rerouteUnavailable = false
        overviewEngines.removeAll()
        autoZoom = NavigationAutoZoom()
        routes = planned
        selectedRouteIndex = index
        navigationEngine = NavigationEngine(route: planned[index])
        navigationStepIndex = 0
        navigationProgress = nil
        lastMatchedPoint = nil
        updateNavigationProgress(coordinate: current)
        if isNavigationOverview {
            rebuildOverview(at: current)
            fitOverview()
        } else {
            applyNavigationCamera(refreshZoom: true)
        }
        updateNavigationLiveActivity(force: true)
        refreshDrivingETA()
    }
}

/// Chooses a reroute when the provider's first result would immediately reverse
/// the car. The rule stays conservative: a missing heading, a first route that
/// already continues forward, or a much slower alternative all keep index 0.
enum RerouteCandidateSelection {
    static let uTurnHeadingDelta: CLLocationDirection = 120
    static let forwardHeadingDelta: CLLocationDirection = 60
    static let maximumDurationRatio = 1.25
    static let maximumExtraDuration: TimeInterval = 180
    static let maximumDistanceRatio = 1.25
    static let maximumExtraDistance: CLLocationDistance = 800
    static let lookAheadMeters: CLLocationDistance = 25

    static func index(in routes: [PlannedRoute], heading: CLLocationDirection?) -> Int {
        guard routes.count > 1, let heading, heading.isFinite, heading >= 0, heading < 360 else { return 0 }
        guard let firstBearing = initialBearing(of: routes[0]) else { return 0 }
        let firstDelta = headingDelta(heading, firstBearing)
        guard firstDelta >= uTurnHeadingDelta else { return 0 }

        let baseline = routes[0]
        var bestIndex = 0
        var bestDelta = firstDelta
        for index in routes.indices.dropFirst() {
            guard let bearing = initialBearing(of: routes[index]) else { continue }
            let delta = headingDelta(heading, bearing)
            guard delta <= forwardHeadingDelta, !isUnreasonablePenalty(routes[index], comparedTo: baseline) else {
                continue
            }
            if delta + 5 < bestDelta
                || (abs(delta - bestDelta) <= 5 && routes[index].durationSeconds < routes[bestIndex].durationSeconds)
                || (abs(delta - bestDelta) <= 5
                    && routes[index].durationSeconds == routes[bestIndex].durationSeconds
                    && index < bestIndex) {
                bestIndex = index
                bestDelta = delta
            }
        }
        return bestIndex
    }

    static func initialBearing(of route: PlannedRoute) -> CLLocationDirection? {
        let points = NavigationEngine.routeGeometry(route)
        guard let start = points.first else { return nil }
        var traveled = 0.0
        var previous = start
        for point in points.dropFirst() {
            traveled += previous.distance(to: point)
            previous = point
            if traveled >= lookAheadMeters {
                return bearing(from: start, to: point)
            }
        }
        guard let end = points.last, start.distance(to: end) >= 8 else { return nil }
        return bearing(from: start, to: end)
    }

    private static func isUnreasonablePenalty(_ candidate: PlannedRoute, comparedTo baseline: PlannedRoute) -> Bool {
        if baseline.durationSeconds > 0, candidate.durationSeconds > 0 {
            if candidate.durationSeconds > baseline.durationSeconds * maximumDurationRatio { return true }
            if candidate.durationSeconds > baseline.durationSeconds + maximumExtraDuration { return true }
        }
        if baseline.distanceMeters > 0, candidate.distanceMeters > 0 {
            if candidate.distanceMeters > baseline.distanceMeters * maximumDistanceRatio { return true }
            if candidate.distanceMeters > baseline.distanceMeters + maximumExtraDistance { return true }
        }
        return false
    }

    private static func headingDelta(_ start: CLLocationDirection, _ end: CLLocationDirection) -> CLLocationDirection {
        let delta = abs(start - end).truncatingRemainder(dividingBy: 360)
        return min(delta, 360 - delta)
    }

    private static func bearing(from start: GeoPoint, to end: GeoPoint) -> CLLocationDirection {
        let lat1 = start.latitude * .pi / 180
        let lat2 = end.latitude * .pi / 180
        let deltaLon = (end.longitude - start.longitude) * .pi / 180
        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }
}

// MARK: - Navigation overview

struct NavigationOverviewRoute: Identifiable {
    let id: Int
    let name: String
    let points: [GeoPoint]
    let trafficSections: [TrafficSection]
    let duration: TimeInterval
    let distance: CLLocationDistance

    // Prefer the current route on shared stretches. The cards remain usable
    // when several alternatives coincide at the current zoom level.
    static func nearest(to coordinate: CLLocationCoordinate2D, within radius: Double,
                        routes: [Self], selected: Int) -> Int? {
        var best: Int?
        var closest = radius
        for route in routes {
            let meters = NavigationEngine.distance(from: coordinate, to: route.points)
            if meters < closest || (route.id == selected && meters == closest) {
                best = route.id
                closest = meters
            }
        }
        return best
    }
}

extension MapSession {
    func toggleNavigationOverview() {
        guard panel == .navigation else { return }
        if isNavigationOverview {
            returnToCurrentLocation()
            return
        }
        guard let current = locationService.coordinate else {
            locationService.requestFreshFix()
            bannerMessage = "正在获取当前位置…"
            return
        }
        cancelHeadingCamera()
        cancelAutoReturn()
        zoomDeadline = nil
        followMode = .none
        isNavigationOverview = true
        overviewManuallyMoved = false
        rebuildOverview(at: current)
        fitOverview()
        requestAlternativesIfNeeded(at: current)
    }

    func chooseNavigationRoute(_ index: Int) {
        guard isNavigationOverview, !isRerouting, !showTrafficOnly, panel == .navigation,
              index != selectedRouteIndex, routes.indices.contains(index),
              overviewRoutes.contains(where: { $0.id == index }) else { return }
        guard let current = locationService.freshCoordinate else {
            locationService.requestFreshFix()
            bannerMessage = "定位更新后请重新选择路线。"
            return
        }
        let candidate = overviewEngines[index] ?? NavigationEngine(route: routes[index])
        let match = candidate.progress(from: current, previousStepIndex: 0)
        guard canJoin(match) else {
            rebuildOverview(at: current)
            requestAlternativesIfNeeded(at: current)
            bannerMessage = "已驶过分岔口，正在检查可用路线。"
            return
        }
        withAnimation(.easeInOut(duration: 0.35)) {
            activateNavigationRoute(index, in: routes)
        }
    }

    private func canJoin(_ progress: NavigationProgress) -> Bool {
        !progress.hasArrived && (progress.distanceOffRouteMeters ?? .infinity) <= OffRouteDetector.minimumDeviation
    }

    private func updateOverviewIfNeeded(_ current: CLLocationCoordinate2D) {
        guard let overviewAnchor, overviewAnchor.distance(to: GeoPoint(current)) >= 30
                || (navigationProgress?.hasArrived == true && overviewRoutes.count > 1) else { return }
        rebuildOverview(at: current)
        requestAlternativesIfNeeded(at: current)
    }

    private func requestAlternativesIfNeeded(at coordinate: CLLocationCoordinate2D) {
        guard transportMode == .driving, navigationRequest == nil, !locationService.isBackgrounded,
              navigationProgress?.isOffRoute != true, navigationProgress?.hasArrived != true,
              Date() >= nextAlternativesRequest, let lastAlternativesOrigin,
              lastAlternativesOrigin.distance(to: GeoPoint(coordinate)) >= (overviewRoutes.count < 2 ? 100 : 500)
        else { return }
        requestNavigationRoutes(from: coordinate, rerouting: false)
    }

    private func replaceOverviewAlternatives(_ planned: [PlannedRoute]) {
        guard let active = selectedRoute, let current = locationService.coordinate,
              let selected = overviewRoutes.first(where: { $0.id == selectedRouteIndex }) else { return }
        var options = [active]
        for var candidate in planned {
            let engine = NavigationEngine(route: candidate)
            let progress = engine.progress(from: current, previousStepIndex: 0)
            guard canJoin(progress) else { continue }
            let points = engine.remainingGeometry(at: progress)
            // A new request often returns the same route with a new origin and ID.
            let strideSize = max(1, points.count / 16)
            if abs(progress.remainingDistanceMeters - selected.distance) < max(50, selected.distance * 0.02),
               stride(from: 0, to: points.count, by: strideSize).allSatisfy({
                   NavigationEngine.distance(from: points[$0].coordinate, to: selected.points) < 25
               }) { continue }
            if options.contains(where: { $0.id == candidate.id }) { candidate.id += "-alternate" }
            options.append(candidate)
        }
        overviewEngines.removeAll()
        routes = options
        selectedRouteIndex = 0
        rebuildOverview(at: current)
        fitOverview()
    }

    private func rebuildOverview(at current: CLLocationCoordinate2D) {
        overviewAnchor = GeoPoint(current)
        overviewRoutes = routes.indices.compactMap { index in
            let route = routes[index]
            let active = index == selectedRouteIndex
            guard !route.isETAOnly, route.mode == transportMode else { return nil }
            if !active, overviewEngines[index] == nil {
                overviewEngines[index] = NavigationEngine(route: route)
            }
            guard let engine = active ? navigationEngine : overviewEngines[index] else { return nil }
            let progress = active ? navigationProgress : engine.progress(from: current, previousStepIndex: 0)
            guard let progress, active || (navigationProgress?.hasArrived != true && canJoin(progress)) else { return nil }
            let points = engine.remainingGeometry(at: progress)
            return NavigationOverviewRoute(id: index, name: route.name, points: points,
                                           trafficSections: active ? engine.remainingTraffic(on: points) : [],
                                           duration: progress.remainingDurationSeconds,
                                           distance: progress.remainingDistanceMeters)
        }
    }

    private func fitOverview() {
        guard isNavigationOverview, !overviewManuallyMoved, !touchingMap, gestureStartDistance == nil,
              !locationService.isBackgrounded else { return }
        var rect = MKMapRect.null
        func include(_ point: GeoPoint) {
            guard CLLocationCoordinate2DIsValid(point.coordinate) else { return }
            let mapPoint = MKMapPoint(point.coordinate)
            rect = rect.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        if let tripStart { include(tripStart) }
        if let end = selectedPlace?.point { include(end) }
        if let fix = locationService.coordinate {
            include(GeoPoint(selectedRoute?.usesGCJGeometry == true ? CoordinateTransform.wgs84ToGcj02(fix) : fix))
        }
        for route in overviewRoutes { route.points.forEach(include) }
        guard !rect.isNull else { return }
        let padded = rect.insetBy(dx: -max(650, rect.width * 0.2), dy: -max(650, rect.height * 0.2))
        withAnimation(.easeInOut(duration: 0.7)) { cameraPosition = .rect(padded) }
    }
}
