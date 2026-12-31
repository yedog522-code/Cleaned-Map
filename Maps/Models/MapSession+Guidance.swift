import CoreLocation
import Foundation
import MapKit

// MARK: - Live guidance requests

extension MapSession {
    func cancelETA() {
        etaTask?.cancel()
        etaTask = nil
        trafficEstimate = nil
        nextETARequest = .distantPast
    }

    /// The ETA endpoint can't be pinned to a user-selected alternative.
    /// Only calibrate the preferred Apple route, and only when distance agrees.
    func refreshDrivingETA() {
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

    func checkForDeviation() {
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

    func cancelNavigationRequest() {
        _ = navigationGeneration.bump()
        navigationRequest?.cancel()
        navigationRequest = nil
        isRerouting = false
    }

    /// Unlike planRoutes(), this keeps the trip, camera preferences, location
    /// stream and ActivityKit session alive until a usable replacement is ready.
    func requestNavigationRoutes(from origin: CLLocationCoordinate2D, rerouting: Bool) {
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
                    for index in planned.indices { planned[index].sourceLabel = L10n.routeProvidedByAMap }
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

    func activateNavigationRoute(_ index: Int, in planned: [PlannedRoute]) {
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
