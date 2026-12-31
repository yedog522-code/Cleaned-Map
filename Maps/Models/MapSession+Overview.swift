import CoreLocation
import Foundation
import MapKit
import SwiftUI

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
            bannerMessage = L10n.fetchingLocation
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
            bannerMessage = L10n.reselectRouteAfterFix
            return
        }
        let candidate = overviewEngines[index] ?? NavigationEngine(route: routes[index])
        let match = candidate.progress(from: current, previousStepIndex: 0)
        guard canJoin(match) else {
            rebuildOverview(at: current)
            requestAlternativesIfNeeded(at: current)
            bannerMessage = L10n.passedForkCheckingRoutes
            return
        }
        withAnimation(.easeInOut(duration: 0.35)) {
            activateNavigationRoute(index, in: routes)
        }
    }

    func canJoin(_ progress: NavigationProgress) -> Bool {
        !progress.hasArrived && (progress.distanceOffRouteMeters ?? .infinity) <= OffRouteDetector.minimumDeviation
    }

    func updateOverviewIfNeeded(_ current: CLLocationCoordinate2D) {
        guard let overviewAnchor, overviewAnchor.distance(to: GeoPoint(current)) >= 30
                || (navigationProgress?.hasArrived == true && overviewRoutes.count > 1) else { return }
        rebuildOverview(at: current)
        requestAlternativesIfNeeded(at: current)
    }

    func requestAlternativesIfNeeded(at coordinate: CLLocationCoordinate2D) {
        guard transportMode == .driving, navigationRequest == nil, !locationService.isBackgrounded,
              navigationProgress?.isOffRoute != true, navigationProgress?.hasArrived != true,
              Date() >= nextAlternativesRequest, let lastAlternativesOrigin,
              lastAlternativesOrigin.distance(to: GeoPoint(coordinate)) >= (overviewRoutes.count < 2 ? 100 : 500)
        else { return }
        requestNavigationRoutes(from: coordinate, rerouting: false)
    }

    func replaceOverviewAlternatives(_ planned: [PlannedRoute]) {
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

    func rebuildOverview(at current: CLLocationCoordinate2D) {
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

    func fitOverview() {
        guard isNavigationOverview, !overviewManuallyMoved, !touchingMap, gestureStartDistance == nil,
              !locationService.isBackgrounded else { return }
        var coordinates: [CLLocationCoordinate2D] = []
        if let tripStart { coordinates.append(tripStart.coordinate) }
        if let end = selectedPlace?.point { coordinates.append(end.coordinate) }
        if let fix = locationService.coordinate {
            coordinates.append(selectedRoute?.usesGCJGeometry == true ? CoordinateTransform.wgs84ToGcj02(fix) : fix)
        }
        for route in overviewRoutes { coordinates.append(contentsOf: route.points.map(\.coordinate)) }
        let rect = Self.mapRect(containing: coordinates)
        guard !rect.isNull else { return }
        let padded = rect.insetBy(dx: -max(650, rect.width * 0.2), dy: -max(650, rect.height * 0.2))
        withAnimation(.easeInOut(duration: 0.7)) { cameraPosition = .rect(padded) }
    }
}
