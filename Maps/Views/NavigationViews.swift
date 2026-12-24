import SwiftUI

struct NavigationBanner: View {
    @Bindable var session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: bannerSymbol)
                    .font(.title)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(bannerInstruction)
                        .font(.headline)
                        .lineLimit(2)
                    Text(MapsFormatters.distance(bannerDistanceMeters))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if session.selectedRoute != nil {
                HStack {
                    Text(MapsFormatters.duration(remainingDurationSeconds))
                    Text("·")
                    Text(MapsFormatters.distance(remainingDistanceMeters))
                    Spacer()
                    Text("到达 \(MapsFormatters.etaClock(remainingDurationSeconds))")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .mapsChromeBackground(
            RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 24 : 16, style: .continuous),
            style: uiStyle,
            classicMaterial: .regularMaterial,
            interactive: false
        )
    }

    private var arrived: Bool {
        session.navigationProgress?.hasArrived == true
    }

    private var bannerSymbol: String {
        if arrived { return "flag.checkered" }
        return session.currentNavigationStep?.symbolName ?? "arrow.up"
    }

    private var bannerInstruction: String {
        if arrived { return "到达目的地" }
        return session.currentNavigationStep?.instruction ?? "沿路线继续前行"
    }

    private var bannerDistanceMeters: Double {
        if arrived { return 0 }
        if let progress = session.navigationProgress {
            return progress.distanceToManeuverMeters
        }
        return session.currentNavigationStep?.distanceMeters ?? 0
    }

    private var remainingDurationSeconds: Double {
        if arrived { return 0 }
        return session.navigationProgress?.remainingDurationSeconds
            ?? session.selectedRoute?.durationSeconds
            ?? 0
    }

    private var remainingDistanceMeters: Double {
        if arrived { return 0 }
        return session.navigationProgress?.remainingDistanceMeters
            ?? session.selectedRoute?.distanceMeters
            ?? 0
    }
}

struct NavigationFooter: View {
    @Bindable var session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle
    @State private var showSteps = false

    var body: some View {
        VStack(spacing: 10) {
            if showSteps, let route = session.selectedRoute {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(route.steps.enumerated()), id: \.element.id) { index, step in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: step.symbolName)
                                    .foregroundStyle(index == session.navigationStepIndex ? MapsTheme.blue : .secondary)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.instruction)
                                        .font(.subheadline.weight(index == session.navigationStepIndex ? .semibold : .regular))
                                    Text(MapsFormatters.distance(stepDistance(index: index, step: step)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(maxHeight: 220)
                .mapsChromeBackground(
                    RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 22 : 16, style: .continuous),
                    style: uiStyle,
                    classicMaterial: .regularMaterial,
                    interactive: false
                )
                .padding(.horizontal, 12)
            }

            HStack(spacing: 12) {
                Menu {
                    Button(showSteps ? "隐藏路线详情" : "路线详情") {
                        showSteps.toggle()
                    }
                    Button {
                        session.setNavigationMapOrientation(.northUp)
                    } label: {
                        if session.navigationMapOrientation == .northUp {
                            Label(NavigationMapOrientation.northUp.title, systemImage: "checkmark")
                        } else {
                            Text(NavigationMapOrientation.northUp.title)
                        }
                    }
                    Button {
                        session.setNavigationMapOrientation(.compass)
                    } label: {
                        if session.navigationMapOrientation == .compass {
                            Label(NavigationMapOrientation.compass.title, systemImage: "checkmark")
                        } else {
                            Text(NavigationMapOrientation.compass.title)
                        }
                    }
                } label: {
                    Label("路线详情", systemImage: "list.bullet")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("路线详情")

                Button {
                    session.endNavigation()
                } label: {
                    Text("结束导航")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, uiStyle.isLiquidGlass ? 10 : 0)
            .modifier(NavigationFooterChrome(style: uiStyle))
            .padding(.horizontal, uiStyle.isLiquidGlass ? 12 : 0)
            .padding(.bottom, 18)
        }
    }

    private func stepDistance(index: Int, step: RouteStep) -> Double {
        if index == session.navigationStepIndex, let progress = session.navigationProgress {
            return progress.hasArrived ? 0 : progress.distanceToManeuverMeters
        }
        return step.distanceMeters
    }
}

private struct NavigationFooterChrome: ViewModifier {
    var style: UIStyle

    func body(content: Content) -> some View {
        if style.isLiquidGlass {
            content.mapsChromeBackground(
                RoundedRectangle(cornerRadius: 24, style: .continuous),
                style: style,
                classicMaterial: .regularMaterial,
                interactive: false
            )
        } else {
            content
        }
    }
}
