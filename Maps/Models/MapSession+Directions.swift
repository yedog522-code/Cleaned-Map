import CoreLocation
import Foundation
import MapKit

// MARK: - Directions and route planning

extension MapSession {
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
        scheduleCategoryBackfill()
        if let selectedPlace {
            searchResults = [selectedPlace]
        }
        planRoutes()
    }

    func planRoutes() {
        planRoutes(trigger: .request)
    }

    func shouldRefreshRoute(at coordinate: CLLocationCoordinate2D) -> Bool {
        guard let routeRefreshAnchor else { return false }
        return GeoPoint(routeRefreshAnchor).distance(to: GeoPoint(coordinate)) > 45
    }

    func planRoutes(trigger: RouteTrigger) {
        if panel == .navigation {
            stopNavigation()
            panel = .directions
            scheduleCategoryBackfill()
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

    func applyPlannedRoutes(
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

    func fallbackToAMapIfNeeded(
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

    func shouldApplyRouteResult(token: Int, mode: TransportMode, destinationID: String) -> Bool {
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

    func cancelRouteWork(clearResults: Bool) {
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
}
