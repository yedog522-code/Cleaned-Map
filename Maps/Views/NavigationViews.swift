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
                VStack(alignment: .leading, spacing: 3) {
                    if let status = session.rerouteStatus {
                        Text(status).font(.title2.bold())
                    } else if !arrived {
                        Text(MapsFormatters.distance(bannerDistanceMeters))
                            .font(.largeTitle.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .contentTransition(.numericText())
                    }
                    Text(bannerInstruction)
                        .font(arrived ? .title2.bold() : .headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }

            if session.selectedRoute != nil, session.rerouteStatus == nil {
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
        if session.rerouteStatus != nil { return "arrow.triangle.turn.up.right.diamond" }
        if arrived { return "flag.checkered" }
        return session.currentNavigationStep?.symbolName ?? "arrow.up"
    }

    private var bannerInstruction: String {
        if session.rerouteStatus != nil { return "已偏离原路线，请留意道路标志" }
        if arrived { return "到达目的地" }
        return session.currentNavigationStep?.instruction ?? "沿路线继续前行"
    }

    private var bannerDistanceMeters: Double {
        if arrived { return 0 }
        if let progress = session.navigationProgress {
            return progress.nextTurnMeters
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

    var body: some View {
        VStack(spacing: 10) {
            if session.isNavigationOverview {
                NavigationOverviewChoices(session: session)
            }
            HStack(spacing: 8) {
                Button {
                    session.toggleNavigationOverview()
                } label: {
                    Label(session.isNavigationOverview ? "跟随" : "全览",
                          systemImage: session.isNavigationOverview ? "location.fill" : "map")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(session.isNavigationOverview ? "恢复导航跟随" : "导航全览")

                Button {
                    session.showNavigationRouteDetails = true
                } label: {
                    Label("详情", systemImage: "list.bullet")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("路线详情")

                Button {
                    session.endNavigation()
                } label: {
                    Text("结束导航")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, uiStyle.isLiquidGlass ? 10 : 0)
        .modifier(NavigationFooterChrome(style: uiStyle))
        .padding(.horizontal, uiStyle.isLiquidGlass ? 12 : 0)
        .padding(.bottom, 18)
        .fullScreenCover(isPresented: $session.showNavigationRouteDetails) {
            NavigationRouteDetailsView(session: session)
                .environment(\.mapsUIStyle, uiStyle)
        }
    }
}

private struct NavigationOverviewChoices: View {
    let session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        HStack(spacing: 8) {
            if session.showTrafficOnly {
                Text("已隐藏路线，查看底图路况")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 54)
            } else if session.overviewRoutes.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(session.overviewRoutes) { option in
                            let active = option.id == session.selectedRouteIndex
                            let progress = active ? session.navigationProgress : nil
                            let time = MapsFormatters.duration(progress?.remainingDurationSeconds ?? option.duration)
                            let distance = MapsFormatters.distance(progress?.remainingDistanceMeters ?? option.distance)
                            Button {
                                session.chooseNavigationRoute(option.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(active ? "当前路线" : "路线 \(option.id + 1)  ·  \(option.name)")
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text("\(time) · \(distance)")
                                        .font(.subheadline.bold())
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: 206, minHeight: 54, alignment: .leading)
                                .foregroundStyle(active ? Color.white : Color.primary)
                                .background(active ? MapsTheme.blue : Color.indigo.opacity(0.13),
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(active || session.isRerouting)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            } else {
                Text("当前路线")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
            if session.transportMode == .driving {
                Button {
                    session.showTrafficOnly.toggle()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: session.showTrafficOnly ? "map" : "car.2")
                        Text(session.showTrafficOnly ? "路线" : "路况").font(.caption.bold())
                    }
                    .frame(width: 54, height: 54)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                }
                .accessibilityLabel(session.showTrafficOnly ? "恢复路线显示" : "隐藏路线查看底图路况")
            }
        }
        .background {
            if !uiStyle.isLiquidGlass {
                RoundedRectangle(cornerRadius: 16).fill(.regularMaterial).padding(-4)
            }
        }
    }
}

struct NavigationRouteDetailsView: View {
    @Bindable var session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headingSection
                    perspectiveSection
                    if session.transportMode != .transit {
                        Toggle("自动缩放", isOn: Binding(
                            get: { session.navigationAutoZoomEnabled },
                            set: { session.setNavigationAutoZoom($0) }
                        ))
                        .font(.body.weight(.semibold))
                        .tint(MapsTheme.blue)
                        .padding(14)
                        .background(choiceFill(selected: false))
                    }
                    routeSummarySection
                    stepsSection
                }
                .padding(20)
            }
            .background(detailBackground)
            .navigationTitle("路线详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        session.showNavigationRouteDetails = false
                        dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
    }

    private var headingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("朝向选择")
                .font(.headline)
            ForEach([NavigationMapOrientation.compass, NavigationMapOrientation.northUp], id: \.title) { orientation in
                choiceRow(
                    title: orientation.title,
                    subtitle: orientation == .compass ? "地图随行进方向转动" : "地图始终保持北向上",
                    selected: session.navigationMapOrientation == orientation
                ) {
                    session.setNavigationMapOrientation(orientation)
                }
            }
        }
    }

    private var perspectiveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("视角选择")
                .font(.headline)
            HStack(spacing: 12) {
                ForEach(NavigationMapPerspective.allCases) { perspective in
                    Button {
                        session.setNavigationPerspective(perspective)
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: perspective == .threeD ? "rotate.3d" : "square")
                                .font(.title2)
                            Text(perspective.title)
                                .font(.headline)
                            Text(perspective.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(choiceFill(selected: session.navigationPerspective == perspective))
                        .overlay {
                            RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 18 : 12, style: .continuous)
                                .strokeBorder(
                                    session.navigationPerspective == perspective ? MapsTheme.blue : Color.clear,
                                    lineWidth: 2.5
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(session.navigationPerspective == perspective ? .isSelected : [])
                }
            }
        }
    }

    private var routeSummarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("行程概览")
                .font(.headline)
            HStack {
                summaryChip(title: "剩余时间", value: MapsFormatters.duration(remainingDurationSeconds))
                summaryChip(title: "剩余距离", value: MapsFormatters.distance(remainingDistanceMeters))
                summaryChip(title: "到达", value: MapsFormatters.etaClock(remainingDurationSeconds))
            }
        }
    }

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("路线步骤")
                .font(.headline)
            if let route = session.selectedRoute {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(route.steps.enumerated()), id: \.element.id) { index, step in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: step.symbolName)
                                .foregroundStyle(index == session.navigationInstructionIndex ? MapsTheme.blue : .secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.instruction)
                                    .font(.subheadline.weight(index == session.navigationInstructionIndex ? .semibold : .regular))
                                Text(MapsFormatters.distance(stepDistance(index: index, step: step)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(choiceFill(selected: false))
            } else {
                Text("暂无路线步骤")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func choiceRow(title: String, subtitle: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(MapsTheme.blue)
                        .font(.title3)
                }
            }
            .padding(14)
            .background(choiceFill(selected: selected))
            .overlay {
                RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 18 : 12, style: .continuous)
                    .strokeBorder(selected ? MapsTheme.blue : Color.clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summaryChip(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(choiceFill(selected: false))
    }

    private func choiceFill(selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 18 : 12, style: .continuous)
            .fill(selected ? MapsTheme.blue.opacity(0.12) : Color.primary.opacity(uiStyle.isLiquidGlass ? 0.07 : 0.05))
    }

    private var detailBackground: some View {
        Group {
            if uiStyle.isLiquidGlass {
                (colorScheme == .dark ? Color.black : Color(.systemGroupedBackground))
            } else {
                Color(.systemGroupedBackground)
            }
        }
        .ignoresSafeArea()
    }

    private var remainingDurationSeconds: Double {
        if session.navigationProgress?.hasArrived == true { return 0 }
        return session.navigationProgress?.remainingDurationSeconds
            ?? session.selectedRoute?.durationSeconds
            ?? 0
    }

    private var remainingDistanceMeters: Double {
        if session.navigationProgress?.hasArrived == true { return 0 }
        return session.navigationProgress?.remainingDistanceMeters
            ?? session.selectedRoute?.distanceMeters
            ?? 0
    }

    private func stepDistance(index: Int, step: RouteStep) -> Double {
        if index == session.navigationInstructionIndex, let progress = session.navigationProgress {
            return progress.hasArrived ? 0 : progress.nextTurnMeters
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
