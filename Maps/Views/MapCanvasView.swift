import MapKit
import SwiftUI

/// Shared route overlay metrics. The selected line stays fully opaque and is
/// drawn above labels so elevated roads cannot cover or wash out the stroke.
enum RouteOverlayStyle {
    static let selectedRed = 0.00
    static let selectedGreen = 0.48
    static let selectedBlue = 1.00
    static let selectedOpacity = 1.0
    static let selectedLineWidth: CGFloat = 7
    static let alternateLineWidth: CGFloat = 5
    static let alternateOpacity = 0.45
    static let walkingLineWidth: CGFloat = 4
    static let walkingOpacity = 0.85
    /// `.aboveRoads` sits under elevated decks, so a route on a viaduct is clipped.
    /// `.aboveLabels` keeps the selected stroke on top of those decks.
    static let selectedOverlayLevel = MKOverlayLevel.aboveLabels

    static var selectedColor: Color {
        Color(
            red: selectedRed,
            green: selectedGreen,
            blue: selectedBlue,
            opacity: selectedOpacity
        )
    }
}

/// Compass placement. The map ignores the safe area, so MapKit's default
/// compass is laid out against the physical top edge and covers the status bar.
enum MapCompassLayout {
    static let trailingPadding: CGFloat = 12
    static let gapBelowChrome: CGFloat = 8

    /// `mapTopInset` is the safe-area top plus the chrome height. The gap is
    /// added once here so the compass clears both the status bar and the banner.
    static func topPadding(mapTopInset: CGFloat) -> CGFloat {
        max(mapTopInset, 0) + gapBelowChrome
    }
}

/// Drawing-only identity for map markers and route strokes.
/// Follow-camera ticks change `cameraPosition` without changing this value, so
/// MapKit can keep the existing overlays instead of remapping every coordinate.
struct MapOverlayIdentity: Equatable {
    var panel: AppPanel
    var isNavigationOverview: Bool
    var showTrafficOnly: Bool
    var tripStart: GeoPoint?
    var searchResults: [Place]
    var selectedPlace: Place?
    var routes: [RouteOverlayKey]
    var selectedRouteIndex: Int
    var overviewRoutes: [OverviewOverlayKey]

    @MainActor
    init(_ session: MapSession) {
        panel = session.panel
        isNavigationOverview = session.isNavigationOverview
        showTrafficOnly = session.showTrafficOnly
        tripStart = session.tripStart
        searchResults = session.searchResults
        selectedPlace = session.selectedPlace
        selectedRouteIndex = session.panel == .navigation ? 0 : session.selectedRouteIndex
        if session.panel == .navigation {
            routes = session.selectedRoute.map { [RouteOverlayKey($0)] } ?? []
        } else {
            routes = session.routes.map(RouteOverlayKey.init)
        }
        overviewRoutes = session.overviewRoutes.map(OverviewOverlayKey.init)
    }
}

struct RouteOverlayKey: Equatable {
    var id: String
    var coordinateCount: Int
    var first: GeoPoint?
    var middle: GeoPoint?
    var last: GeoPoint?
    var segmentCount: Int
    var trafficCount: Int
    var trafficFirst: GeoPoint?
    var trafficLast: GeoPoint?

    init(_ route: PlannedRoute) {
        id = route.id
        coordinateCount = route.coordinates.count
        first = route.coordinates.first
        middle = route.coordinates.isEmpty ? nil : route.coordinates[route.coordinates.count / 2]
        last = route.coordinates.last
        segmentCount = route.segments.count
        trafficCount = route.trafficSections.count
        trafficFirst = route.trafficSections.first?.coordinates.first
        trafficLast = route.trafficSections.last?.coordinates.last
    }
}

struct OverviewOverlayKey: Equatable {
    var id: Int
    var pointCount: Int
    var first: GeoPoint?
    var last: GeoPoint?
    var trafficCount: Int

    init(_ route: NavigationOverviewRoute) {
        id = route.id
        pointCount = route.points.count
        first = route.points.first
        last = route.points.last
        trafficCount = route.trafficSections.count
    }
}

struct MapCanvasView: View {
    @Bindable var session: MapSession
    @Namespace private var mapScope
    @GestureState private var dragging = false
    @GestureState private var pinching = false
    @GestureState private var rotating = false

    var body: some View {
        MapReader { proxy in
            canvas
                .simultaneousGesture(SpatialTapGesture().onEnded { event in
                    session.dismissKeyboard()
                    guard session.isNavigationOverview, !session.showTrafficOnly,
                          let coordinate = proxy.convert(event.location, from: .local),
                          let edge = proxy.convert(CGPoint(x: event.location.x + 22, y: event.location.y), from: .local),
                          let index = NavigationOverviewRoute.nearest(
                            to: coordinate, within: GeoPoint(coordinate).distance(to: GeoPoint(edge)),
                            routes: session.overviewRoutes, selected: session.selectedRouteIndex
                          ) else { return }
                    session.chooseNavigationRoute(index)
                })
        }
    }

    private var canvas: some View {
        Map(position: $session.cameraPosition, interactionModes: .all, scope: mapScope) {
            if session.panel == .navigation {
                UserAnnotation { userLocation in
                    NavigationHeadingArrowView(
                        session: session,
                        compass: NavigationHeadingArrow.headingDegrees(from: userLocation.heading),
                        course: userLocation.location?.course
                    )
                }
            } else {
                UserAnnotation()
            }

            MapDrawnOverlays(identity: MapOverlayIdentity(session), session: session)
        }
        // Map keeps the UserAnnotation created on first appearance. Recreate it
        // when navigation starts so the directional arrow replaces the home dot.
        .id(session.panel == .navigation)
        .mapStyle(session.mapStyle)
        .mapControls {
            MapScaleView()
        }
        .overlay(alignment: .topTrailing) {
            MapCompass(scope: mapScope)
                .padding(.top, MapCompassLayout.topPadding(mapTopInset: session.mapTopInset))
                .padding(.trailing, MapCompassLayout.trailingPadding)
        }
        // The overlay compass is outside the Map. The scope has to wrap both,
        // otherwise the compass stays at 北 and a tap cannot reset the heading.
        .mapScope(mapScope)
        .safeAreaPadding(.bottom, session.mapBottomInset)
        .safeAreaPadding(.top, session.isNavigationOverview ? session.mapTopInset : 0)
        .onMapCameraChange(frequency: .continuous) { context in
            session.updateMapCamera(context.camera, positionedByUser: session.cameraPosition.positionedByUser)
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            guard CLLocationCoordinate2DIsValid(context.region.center) else { return }
            session.visibleRegion = context.region
            session.finishMapCameraChange(context.camera, positionedByUser: session.cameraPosition.positionedByUser)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 3).updating($dragging) { _, value, _ in
            value = true
        }, isEnabled: session.panel == .navigation)
        .simultaneousGesture(MagnifyGesture().updating($pinching) { _, value, _ in
            value = true
        }, isEnabled: session.panel == .navigation)
        .simultaneousGesture(RotateGesture().updating($rotating) { _, value, _ in
            value = true
        }, isEnabled: session.panel == .navigation)
        .onChange(of: [dragging, pinching, rotating]) { _, states in
            session.mapGestureChanged(
                active: states.contains(true),
                panned: dragging,
                pinched: pinching
            )
        }
    }
}

/// Markers and route strokes. Equality ignores camera, heading and progress so
/// follow updates only move the map and the puck.
private struct MapDrawnOverlays: MapContent, Equatable {
    let identity: MapOverlayIdentity
    let session: MapSession

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity
    }

    var body: some MapContent {
        if identity.isNavigationOverview, let start = identity.tripStart {
            Marker("起点", systemImage: "flag.fill", coordinate: start.coordinate).tint(.green)
        }
        ForEach(session.searchResults) { place in
            Marker(place.name, coordinate: place.coordinate)
                .tint(place.id == session.selectedPlace?.id ? MapsTheme.pin : MapsTheme.blue)
        }

        if let place = session.selectedPlace, !session.searchResults.contains(where: { $0.id == place.id }) {
            Marker(place.name, coordinate: place.coordinate)
                .tint(MapsTheme.pin)
        }

        if identity.isNavigationOverview {
            if !identity.showTrafficOnly {
                OverviewOverlays(routes: session.overviewRoutes, selected: session.selectedRouteIndex)
            }
        } else {
            RouteOverlays(
                routes: identity.panel == .navigation ? session.selectedRoute.map { [$0] } ?? [] : session.routes,
                selectedRouteIndex: identity.selectedRouteIndex
            )
        }
    }
}

/// Directional navigation puck. UserAnnotation keeps MapKit's China-aligned placement.
private struct NavigationHeadingArrowView: View {
    let session: MapSession
    let compass: CLLocationDirection?
    let course: CLLocationDirection?

    var body: some View {
        // Subscribe here so heading and pitch changes only invalidate the arrow.
        let heading = session.motionHeading ?? NavigationHeadingArrow.preferredHeading(
            compass: session.locationService.headingDegrees ?? compass,
            course: session.locationService.courseDegrees ?? course
        )
        let rotation = NavigationHeadingArrow.rotationDegrees(
            userHeading: heading,
            mapHeading: session.mapCameraHeading
        )
        NavigationArrowPuck(
            headingDegrees: rotation,
            pitchDegrees: session.mapCameraPitch
        )
        .accessibilityLabel("当前位置朝向")
    }
}

/// Navigation puck that lies on the map surface in 3D. Heading rotates in the
/// ground plane first, then the camera pitch tilts and foreshortens the puck.
/// At pitch 0 it reduces to the original flat, rotated puck.
struct NavigationArrowPuck: View {
    let headingDegrees: Double
    let pitchDegrees: Double

    var body: some View {
        Image(systemName: "location.north.fill")
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Circle().fill(MapsTheme.blue))
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.22), radius: 4, y: 1)
            .modifier(
                NavigationArrowGroundPerspective(
                    headingDegrees: headingDegrees,
                    pitchDegrees: pitchDegrees
                )
            )
            .accessibilityHidden(true)
    }
}

/// Rotates the puck in the ground plane, then applies the pitched-camera
/// perspective around the puck center so the annotation anchor stays put.
private struct NavigationArrowGroundPerspective: GeometryEffect {
    var headingDegrees: Double
    var pitchDegrees: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(headingDegrees, pitchDegrees) }
        set {
            headingDegrees = newValue.first
            pitchDegrees = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(
            NavigationArrowPerspective.transform(
                size: size,
                headingDegrees: headingDegrees,
                pitchDegrees: pitchDegrees
            )
        )
    }
}

private struct OverviewOverlays: MapContent {
    let routes: [NavigationOverviewRoute]
    let selected: Int

    var body: some MapContent {
        ForEach(routes) { route in
            if route.points.count >= 2 {
                MapPolyline(coordinates: route.points.map(\.coordinate))
                    .stroke(route.id == selected ? RouteOverlayStyle.selectedColor : Color.indigo.opacity(0.68),
                            style: StrokeStyle(
                                lineWidth: route.id == selected ? RouteOverlayStyle.selectedLineWidth : 6,
                                lineCap: .round, lineJoin: .round
                            ))
                    .mapOverlayLevel(level: route.id == selected ? .aboveLabels : .aboveRoads)
                if route.id == selected {
                    TrafficOverlays(sections: route.trafficSections)
                }
            }
        }
    }
}

/// Preserve the blue edges. Missing/unknown traffic stays blue.
private struct TrafficOverlays: MapContent {
    let sections: [TrafficSection]

    var body: some MapContent {
        ForEach(sections) { section in
            MapPolyline(coordinates: section.coordinates.map(\.coordinate))
                .stroke(section.status.color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .mapOverlayLevel(level: RouteOverlayStyle.selectedOverlayLevel)
        }
    }
}

private extension TrafficSection.Status {
    var color: Color {
        switch self {
        case .clear: .green
        case .slow: .orange
        case .congested: .red
        case .severe: Color(red: 0.64, green: 0.02, blue: 0.17)
        }
    }
}

/// Isolated from live navigation progress so GPS ticks do not rebuild the route stroke.
/// Coordinates are copied once per route identity so MapKit keeps a stable overlay.
private struct RouteOverlays: MapContent, Equatable {
    let routes: [PlannedRoute]
    let selectedRouteIndex: Int

    var body: some MapContent {
        ForEach(Array(routes.enumerated()), id: \.element.id) { index, route in
            if index == selectedRouteIndex, !route.segments.isEmpty {
                ForEach(route.segments) { segment in
                    MapPolyline(coordinates: segment.mapCoordinates)
                        .stroke(
                            segment.kind == .walking
                                ? Color.gray.opacity(RouteOverlayStyle.walkingOpacity)
                                : RouteOverlayStyle.selectedColor,
                            style: StrokeStyle(
                                lineWidth: segment.kind == .walking
                                    ? RouteOverlayStyle.walkingLineWidth
                                    : RouteOverlayStyle.selectedLineWidth,
                                lineCap: .round,
                                lineJoin: .round,
                                dash: segment.kind == .walking ? [7, 6] : []
                            )
                        )
                        .mapOverlayLevel(level: RouteOverlayStyle.selectedOverlayLevel)
                }
            } else if route.coordinates.count >= 2 {
                MapPolyline(coordinates: route.mapCoordinates)
                    .stroke(
                        index == selectedRouteIndex
                            ? RouteOverlayStyle.selectedColor
                            : Color.gray.opacity(RouteOverlayStyle.alternateOpacity),
                        style: StrokeStyle(
                            lineWidth: index == selectedRouteIndex
                                ? RouteOverlayStyle.selectedLineWidth
                                : RouteOverlayStyle.alternateLineWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .mapOverlayLevel(
                        level: index == selectedRouteIndex
                            ? RouteOverlayStyle.selectedOverlayLevel
                            : .aboveRoads
                    )
            }
            if index == selectedRouteIndex {
                TrafficOverlays(sections: route.trafficSections)
            }
        }
    }
}
