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
    @ObservationIgnored var navigationCamera: MapCamera?
    var panel: AppPanel = .home
    var detent: SheetDetent = .collapsed

    internal(set) var searchText = ""
    internal(set) var isCompleting = false
    internal(set) var searchError: String?
    internal(set) var suggestions: [SearchSuggestion] = []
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
    internal(set) var navigationProgress: NavigationProgress?
    @ObservationIgnored var navigationEngine: NavigationEngine?
    @ObservationIgnored var lastMatchedPoint: GeoPoint?
    internal(set) var isNavigationOverview = false
    internal(set) var tripStart: GeoPoint?
    internal(set) var overviewRoutes: [NavigationOverviewRoute] = []
    var showTrafficOnly = false
    internal(set) var isRerouting = false
    internal(set) var rerouteUnavailable = false
    var rerouteStatus: String? {
        if isRerouting { return L10n.rerouting }
        if rerouteUnavailable { return L10n.rerouteUnavailable }
        return nil
    }
    internal(set) var motionHeading: CLLocationDirection?
    @ObservationIgnored var drivingHeading = DrivingHeading()
    @ObservationIgnored var deviation = OffRouteDetector()
    @ObservationIgnored var navigationRequest: Task<Void, Never>?
    @ObservationIgnored var navigationGeneration = RequestGeneration()
    @ObservationIgnored var overviewAnchor: GeoPoint?
    @ObservationIgnored var overviewEngines: [Int: NavigationEngine] = [:]
    @ObservationIgnored var overviewManuallyMoved = false
    @ObservationIgnored var lastAlternativesOrigin: GeoPoint?
    @ObservationIgnored var nextAlternativesRequest = Date.distantPast
    @ObservationIgnored var etaTask: Task<Void, Never>?
    @ObservationIgnored var nextETARequest = Date.distantPast
    @ObservationIgnored var trafficEstimate: DrivingETA?
    @ObservationIgnored var returnTask: Task<Void, Never>?
    @ObservationIgnored var releasedAt: ContinuousClock.Instant?
    @ObservationIgnored var returnTiming: NavigationReturnTiming?
    @ObservationIgnored var returningUntil: ContinuousClock.Instant?
    @ObservationIgnored var gestureStartCenter: GeoPoint?
    @ObservationIgnored var touchingMap = false
    @ObservationIgnored var gesturePanned = false
    @ObservationIgnored var gesturePinched = false
    @ObservationIgnored var gestureRotated = false
    @ObservationIgnored var applyCenteredZoomAfterGesture = false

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

    @ObservationIgnored var provider: MapDataProvider
    let amapTransitProvider: MapDataProvider
    @ObservationIgnored var routeAwaitingFix = false
    enum RouteTrigger { case request, firstFix, movement }
    @ObservationIgnored var routeTrigger: RouteTrigger = .request
    @ObservationIgnored var routeRefreshAnchor: CLLocationCoordinate2D?
    @ObservationIgnored var lastRouteDestinationID: String?
    @ObservationIgnored var lastRouteMode: TransportMode?
    @ObservationIgnored var headingCameraTask: Task<Void, Never>?
    @ObservationIgnored var navigationCameraDistance = NavigationCameraFraming.defaultDistance
    @ObservationIgnored var autoZoom = NavigationAutoZoom()
    @ObservationIgnored var gestureStartDistance: CLLocationDistance?
    @ObservationIgnored var zoomDeadline: ContinuousClock.Instant?
    var manualZoomForTrip = false
    @ObservationIgnored let usesInjectedProvider: Bool
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var activeCategory: PlaceCategory?
    @ObservationIgnored var routeTask: Task<Void, Never>?
    @ObservationIgnored var reverseGeocodeTask: Task<Void, Never>?
    @ObservationIgnored var searchGeneration = RequestGeneration()
    @ObservationIgnored var routeGeneration = RequestGeneration()
    @ObservationIgnored var reverseGeocodeGeneration = RequestGeneration()
    @ObservationIgnored var assignmentGeneration = RequestGeneration()
    @ObservationIgnored var categoryBackfillTask: Task<Void, Never>?
    @ObservationIgnored var categoryBackfillNeedsRerun = false
    @ObservationIgnored var suggestionCategoryTask: Task<Void, Never>?
    @ObservationIgnored var nextSuggestionCategoryIndex = 0
    @ObservationIgnored var suggestionCategoryCache: [SuggestionKey: (category: String?, categoryCode: String)] = [:]

    struct SuggestionKey: Hashable {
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
    @ObservationIgnored var didApplyInitialLocation = false
    @ObservationIgnored var searchAwaitingFirstFix = false
    @ObservationIgnored var pendingRecenter = false
    @ObservationIgnored var mayFitResponse = false
    @ObservationIgnored var pendingFrequentCurrentLocation = false
    @ObservationIgnored var lastLiveActivityState: NavigationActivityAttributes.ContentState?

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

    var searchCenter: CLLocationCoordinate2D {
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
        refreshScreenWake()
        if backgrounded {
            cancelHeadingCamera()
            cancelAutoReturn()
            touchingMap = false
            gestureStartCenter = nil
            gestureStartDistance = nil
            gesturePanned = false
            gesturePinched = false
            gestureRotated = false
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

    func handleFixFailure() {
        if routeAwaitingFix, panel == .directions {
            routeError = L10n.locationUnavailableThenAutoRoute
        }
        if pendingRecenter || pendingFrequentCurrentLocation {
            bannerMessage = L10n.locationUnavailableRetry
            pendingRecenter = false
            pendingFrequentCurrentLocation = false
            followMode = .none
        }
    }

    func refreshProvider() {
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
        bannerMessage = settings.hasAMapKey ? L10n.amapKeySaved : L10n.amapKeyCleared
    }

    func setDataSource(_ source: MapDataSource) {
        settings.dataSource = source
        refreshProvider()
        if source == .amap && !settings.isRestoringAMapKey && !settings.hasAMapKey {
            bannerMessage = MapDataError.missingAMapKey.errorDescription
        } else {
            bannerMessage = L10n.switchedTo(source.title)
        }
    }

    func handleLocationUpdate() {
        guard let coordinate = locationService.coordinate else {
            guard !locationService.isAuthorized else { return }
            if pendingRecenter || pendingFrequentCurrentLocation || panel == .navigation {
                bannerMessage = L10n.locationDeniedAllowInSettings
            }
            pendingRecenter = false
            pendingFrequentCurrentLocation = false
            followMode = .none
            if cameraPosition.followsUserLocation { cameraPosition = .region(visibleRegion) }
            if panel == .navigation {
                stopNavigation()
                panel = .directions
                detent = .large
                scheduleCategoryBackfill()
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
            bannerMessage = L10n.locationDeniedAllowInSettings
            return
        }
        if detent == .large { detent = .medium }
        mayFitResponse = false
        guard locationService.coordinate != nil else {
            pendingRecenter = true
            followMode = .follow
            bannerMessage = locationService.authorization == .notDetermined
                ? L10n.allowLocationToShowPosition : L10n.fetchingLocation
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
                bannerMessage = L10n.locationDeniedAllowInSettings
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
        guard panel == .navigation, !locationService.isBackgrounded else { return }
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
                gestureRotated = false
            }
        }
        guard !isNavigationOverview else {
            overviewManuallyMoved = true
            return
        }
        // A pitched pan changes MapKit's reported distance. Only a genuine
        // pinch or centered zoom keeps follow, and a pan never re-centers on release.
        let zoomed = abs(camera.distance - start) > start * 0.05
        // A pitched pan or two-finger rotation can change MapKit's reported
        // distance. Only a genuine pinch or centered zoom keeps follow.
        let panOrRotateWithoutPinch = (gesturePanned || gestureRotated) && !gesturePinched
        if transportMode != .transit, zoomed, !panOrRotateWithoutPinch {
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
        // A concurrent drag callback must not erase a pinch or rotation recorded for this gesture.
        if !touchingMap {
            gesturePinched = false
            gestureRotated = false
        }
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
    func mapGestureChanged(active: Bool, panned: Bool, pinched: Bool = false, rotated: Bool = false) {
        guard panel == .navigation else { return }
        if active {
            if !touchingMap {
                gesturePanned = false
                gesturePinched = false
                gestureRotated = false
                applyCenteredZoomAfterGesture = false
            }
            touchingMap = true
            gesturePanned = gesturePanned || panned
            gesturePinched = gesturePinched || pinched
            gestureRotated = gestureRotated || rotated
            // MapKit's positionedByUser flag can lag the first drag frame.
            if panned || rotated { followMode = .none }
            cancelAutoReturn()
            cancelHeadingCamera()
            zoomDeadline = nil
            if isNavigationOverview { overviewManuallyMoved = true }
        } else {
            touchingMap = false
            if gestureStartDistance == nil {
                gesturePanned = false
                gesturePinched = false
                gestureRotated = false
                if applyCenteredZoomAfterGesture {
                    applyCenteredZoomAfterGesture = false
                    applyNavigationCamera()
                }
            }
            scheduleAutoReturn()
        }
    }

    func cancelAutoReturn() {
        returnTask?.cancel()
        returnTask = nil
        returnTiming = nil
        releasedAt = nil
        returningUntil = nil
    }

    func scheduleAutoReturn() {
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

    func resumeNavigationFollow(animation: TimeInterval) {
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
        gestureRotated = false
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
        scheduleCategoryBackfill()
        if !cameraPosition.followsUserLocation { followMode = .none }
        frequentAssignment = nil
        pendingCustomFrequentTitle = ""
        pendingRecenter = false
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
        pauseCategoryBackfill()
        locationService.setNavigating(true, walking: transportMode == .walking)
        if let coordinate = locationService.coordinate {
            updateNavigationProgress(coordinate: coordinate)
        }
        applyNavigationCamera(refreshZoom: true, initial: true)
        startNavigationLiveActivity()
        refreshDrivingETA()
        refreshScreenWake()
    }

    func endNavigation() {
        guard panel == .navigation else { return }
        stopNavigation()
        panel = .directions
        detent = .large
        scheduleCategoryBackfill()
        if let route = selectedRoute { fit(route: route) }
    }

    func stopNavigation() {
        guard panel == .navigation else { return }
        cancelNavigationRequest()
        cancelAutoReturn()
        cancelETA()
        touchingMap = false
        gesturePanned = false
        gesturePinched = false
        gestureRotated = false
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
        lastLiveActivityState = nil
        NavigationLiveActivityManager.shared.end()
        locationService.setNavigating(false)
        ScreenWakeController.shared.update(
            isNavigating: false,
            isBackgrounded: locationService.isBackgrounded
        )
    }

    func refreshScreenWake() {
        ScreenWakeController.shared.update(
            isNavigating: panel == .navigation,
            isBackgrounded: locationService.isBackgrounded
        )
    }

    func distanceText(for place: Place) -> String? {
        guard let user = locationService.distanceLocation else { return nil }
        return MapsFormatters.distance(user.distance(from: place.point.location))
    }

    func clearBanner() {
        bannerMessage = nil
    }

    func cancelAllWork() {
        cancelSearchWork()
        cancelRouteWork(clearResults: true)
        selectedRouteIndex = 0
        lastRouteDestinationID = nil
        lastRouteMode = nil
        _ = assignmentGeneration.bump()
    }

    func resumeVisibleQueriesAfterProviderChange() {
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
    func applyNativeFollowCamera() {
        mayFitResponse = false
        cameraPosition = .userLocation(
            followsHeading: followMode == .heading,
            fallback: .region(visibleRegion)
        )
    }

    /// Only compass events are coalesced. GPS, recenter and mode changes apply immediately.
    func scheduleHeadingCamera() {
        guard panel == .navigation, followMode == .heading, navigationMapOrientation == .compass,
              headingCameraTask == nil else { return }
        headingCameraTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.headingCameraTask = nil
            self.applyNavigationCamera()
        }
    }

    func cancelHeadingCamera() {
        headingCameraTask?.cancel()
        headingCameraTask = nil
    }

    /// Navigation camera. Heading-up shares the puck’s motion-aware heading.
    /// The puck is framed in the visible map: lower third when heading-up,
    /// visual center when north-up. Native `.userLocation` cannot apply that offset.
    func applyNavigationCamera(refreshZoom: Bool = false, initial: Bool = false) {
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
        updateMapCameraHeading(framed.heading)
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

    nonisolated static func mapRect(containing coordinates: [CLLocationCoordinate2D]) -> MKMapRect {
        var rect = MKMapRect.null
        for coordinate in coordinates where CLLocationCoordinate2DIsValid(coordinate) {
            let point = MKMapPoint(coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        return rect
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

    func look(at coordinate: CLLocationCoordinate2D, distance: CLLocationDistance) {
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

    func fit(places: [Place]) {
        guard !places.isEmpty else { return }
        if places.count == 1, let place = places.first {
            look(at: place.coordinate, distance: 1400)
            return
        }
        let rect = Self.mapRect(containing: places.map(\.coordinate))
        guard !rect.isNull else { return }
        cameraPosition = .rect(rect.insetBy(dx: -rect.size.width * 0.25, dy: -rect.size.height * 0.25))
    }

    func fit(route: PlannedRoute?) {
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
        let rect = Self.mapRect(containing: points.map(\.coordinate))
        guard !rect.isNull else { return }
        let padded = rect.insetBy(dx: -max(rect.size.width * 0.2, 800), dy: -max(rect.size.height * 0.35, 800))
        // MapKit already fits rects to the safe area above the card.
        cameraPosition = .rect(padded)
    }

    func updateNavigationProgress(coordinate: CLLocationCoordinate2D) {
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

    func startNavigationLiveActivity() {
        let state = currentLiveActivityState()
        lastLiveActivityState = state
        NavigationLiveActivityManager.shared.start(
            destinationName: selectedPlace?.name ?? L10n.destination,
            transportModeTitle: transportMode.title,
            state: state
        )
    }

    func updateNavigationLiveActivity(force: Bool = false) {
        guard panel == .navigation else { return }
        let state = currentLiveActivityState()
        let manager = NavigationLiveActivityManager.shared
        guard NavigationLiveActivityPublishPolicy.shouldSend(
            cached: lastLiveActivityState,
            next: state,
            force: force,
            hasLivePublisher: manager.hasLivePublisher,
            startInFlight: manager.startInFlight
        ) else { return }
        lastLiveActivityState = state
        manager.update(
            destinationName: selectedPlace?.name ?? L10n.destination,
            transportModeTitle: transportMode.title,
            state: state,
            force: force
        )
    }

    func currentLiveActivityState() -> NavigationActivityAttributes.ContentState {
        let arrived = navigationProgress?.hasArrived == true
        if let rerouteStatus, !arrived {
            // Never present a stale turn or a misleading "0 m" during a detour.
            return NavigationActivityAttributes.ContentState(
                maneuverInstruction: L10n.offRouteStatus(rerouteStatus),
                maneuverSymbolName: "arrow.triangle.turn.up.right.diamond",
                distanceToManeuverMeters: -1, remainingTimeSeconds: -1,
                remainingDistanceMeters: -1, etaText: "—", hasArrived: false
            )
        }
        return NavigationLiveActivityFormatting.contentState(
            instruction: currentNavigationStep?.instruction ?? L10n.continueOnRoute,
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
