import SwiftUI

struct DirectionsPanelView: View {
    @Bindable var session: MapSession
    @Binding var scrollAtTop: Bool
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button {
                        if let place = session.selectedPlace {
                            session.selectPlace(place)
                        } else {
                            session.collapseHome()
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.headline)
                    }
                    Text(L10n.directions)
                        .font(.title3.weight(.bold))
                    Spacer()
                    Button(L10n.end) { session.collapseHome() }
                }
                .padding(.horizontal, 16)

                VStack(alignment: .leading, spacing: 8) {
                    Label(L10n.myLocation, systemImage: "location.fill")
                        .foregroundStyle(MapsTheme.blue)
                    Label(session.selectedPlace?.name ?? L10n.destination, systemImage: "mappin.circle.fill")
                        .foregroundStyle(MapsTheme.pin)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)

                Picker(L10n.travelMode, selection: $session.transportMode) {
                    ForEach(TransportMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbolName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if let label = session.transitAssistMessage, session.transportMode == .transit {
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                }

                if session.isPlanningRoute {
                    ProgressView(L10n.planningRoute)
                        .frame(maxWidth: .infinity, minHeight: 80)
                    if session.transportMode == .transit && !session.settings.hasAMapKey {
                        transitAssistButtons
                    }
                } else if session.routes.isEmpty {
                    transitEmptyState
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(session.routes.enumerated()), id: \.element.id) { index, route in
                            Button {
                                session.selectRoute(index)
                            } label: {
                                routeCard(route, selected: index == session.selectedRouteIndex)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)

                    if session.selectedRoute?.isETAOnly == true || session.showsTransitAssistActions {
                        transitAssistButtons
                    } else {
                        Button {
                            session.startNavigation()
                        } label: {
                            Text(L10n.startNavigation)
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MapsTheme.blue)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                    }
                }
            }
            .padding(.bottom, 8)
        }
        .mapsSheetScrollContainer(detent: session.detent, scrollAtTop: $scrollAtTop)
    }

    @ViewBuilder
    private var transitEmptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.routeError ?? L10n.noRouteAvailable)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.retry) { session.planRoutes() }
            if session.transportMode == .transit || session.showsTransitAssistActions {
                transitAssistButtons
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var transitAssistButtons: some View {
        VStack(spacing: 10) {
            Button {
                session.openTransitInAppleMaps()
            } label: {
                Label(L10n.viewTransitInAppleMaps, systemImage: "map")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(MapsTheme.blue)

            if !session.settings.hasAMapKey {
                Button {
                    session.openAMapKeySettings()
                } label: {
                    Label(L10n.enterAMapKeyForTransit, systemImage: "key.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func routeCard(_ route: PlannedRoute, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(MapsFormatters.duration(route.durationSeconds))
                    .font(.headline)
                Spacer()
                if let arrival = route.arrivalDate {
                    Text(MapsFormatters.clock(arrival))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(MapsFormatters.etaClock(route.durationSeconds))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Text(routeSummary(route))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if route.mode == .transit {
                transitBadges(route)
                if selected {
                    ForEach(route.steps.prefix(6)) { step in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: step.symbolName)
                                .foregroundStyle(step.symbolName == "figure.walk" ? Color.secondary : MapsTheme.blue)
                                .frame(width: 18)
                            Text(step.instruction)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            selected ? MapsTheme.blue.opacity(0.12) : (uiStyle.isLiquidGlass ? Color.primary.opacity(0.07) : Color(.secondarySystemFill)),
            in: RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 16 : 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 16 : 12, style: .continuous)
                .stroke(selected ? MapsTheme.blue : (uiStyle.isLiquidGlass ? Color.white.opacity(0.28) : Color.clear), lineWidth: selected ? 2 : 0.7)
        )
    }

    private func routeSummary(_ route: PlannedRoute) -> String {
        var parts = [MapsFormatters.distance(route.distanceMeters), route.name]
        if let walking = route.walkingDistanceMeters {
            parts.append(L10n.walkingDistance(MapsFormatters.distance(walking)))
        }
        if let transfers = route.transferCount {
            parts.append(transfers == 0 ? L10n.noTransfer : L10n.transfers(transfers))
        }
        if let fare = route.fareText {
            parts.append(fare)
        }
        if let departure = route.departureDate {
            parts.append(L10n.departsAt(MapsFormatters.clock(departure)))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func transitBadges(_ route: PlannedRoute) -> some View {
        let names = route.steps.compactMap(\.lineName)
        if !names.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                        Text(shortLineName(name))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(MapsTheme.blue.opacity(0.14), in: Capsule())
                            .foregroundStyle(MapsTheme.blue)
                    }
                }
            }
            .scrollDisabled(false)
        }
    }

    private func shortLineName(_ name: String) -> String {
        if let range = name.range(of: "(") {
            return String(name[..<range.lowerBound])
        }
        return name
    }
}
