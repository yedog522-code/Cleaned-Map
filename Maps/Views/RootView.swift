import SwiftUI

struct RootView: View {
    @Bindable var session: MapSession
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("maps.uiStyle") private var storedUIStyle = UIStyle.liquidGlass27.rawValue

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                MapCanvasView(session: session)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    topChrome
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.size.height.rounded()
                        } action: { height in
                            session.updateMapViewport(
                                size: session.mapSize,
                                topInset: proxy.safeAreaInsets.top + height,
                                bottomInset: session.mapBottomInset
                            )
                        }
                    Spacer(minLength: 0)
                        .allowsHitTesting(false)
                    if session.panel != .navigation {
                        BottomSheetContainer(session: session, safeBottom: proxy.safeAreaInsets.bottom)
                    } else {
                        NavigationFooter(session: session)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height in
                                session.updateMapViewport(
                                    size: session.mapSize, topInset: session.mapTopInset,
                                    bottomInset: height + proxy.safeAreaInsets.bottom
                                )
                            }
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if session.panel == .navigation {
                    Button {
                        session.returnToCurrentLocation()
                    } label: {
                        Image(systemName: session.followMode == .none ? "location" : "location.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(session.followMode == .none ? Color.primary : MapsTheme.blue)
                            .frame(width: 44, height: 44)
                            .mapsChromeBackground(Circle(), style: session.settings.uiStyle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.returnToCurrentLocation)
                    .padding(.trailing, 16)
                    .padding(.bottom, max(session.mapBottomInset - proxy.safeAreaInsets.bottom, 0) + 12)
                }
            }
            .onChange(of: proxy.size, initial: true) { _, size in
                // The map extends under the system bars. Measure the same full height.
                let insets = proxy.safeAreaInsets
                session.updateMapViewport(
                    size: CGSize(width: size.width, height: size.height + insets.top + insets.bottom),
                    topInset: max(session.mapTopInset, insets.top + 118),
                    bottomInset: session.mapBottomInset
                )
            }
        }
        .ignoresSafeArea(.keyboard)
        .environment(\.mapsUIStyle, session.settings.uiStyle)
        .sheet(isPresented: $session.showStyleSheet) {
            MapStyleSheet(session: session)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
                .presentationBackground {
                    sheetPresentationBackground(session.settings.uiStyle)
                }
                .environment(\.mapsUIStyle, session.settings.uiStyle)
        }
        .sheet(isPresented: $session.showProfileSheet) {
            profileSettings
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .environment(\.mapsUIStyle, session.settings.uiStyle)
        }
        .onAppear {
            session.onAppear()
            syncStyleFromStorage()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { session.setBackgrounded(true) }
            if phase == .active { session.setBackgrounded(false) }
        }
        .onChange(of: session.settings.uiStyle) { _, style in
            storedUIStyle = style.rawValue
        }
        .onChange(of: storedUIStyle) { _, raw in
            if let style = UIStyle(rawValue: raw), session.settings.uiStyle != style {
                session.settings.uiStyle = style
            }
        }
    }

    private func syncStyleFromStorage() {
        if let style = UIStyle(rawValue: storedUIStyle) {
            session.settings.uiStyle = style
        } else {
            storedUIStyle = session.settings.uiStyle.rawValue
        }
    }

    @ViewBuilder
    private var profileSettings: some View {
        let content = ProfileSettingsView(session: session)
        if #available(iOS 26.0, *) {
            // Let the system sheet follow the display corners without a second outline.
            content
        } else {
            content.presentationBackground {
                sheetPresentationBackground(session.settings.uiStyle)
            }
        }
    }

    @ViewBuilder
    private func sheetPresentationBackground(_ style: UIStyle) -> some View {
        if style.isLiquidGlass {
            Color.clear
                .mapsChromeBackground(
                    RoundedRectangle(cornerRadius: MapsTheme.glassSheetCorner, style: .continuous),
                    style: style,
                    classicMaterial: .regularMaterial,
                    interactive: false
                )
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    @ViewBuilder
    private var topChrome: some View {
        VStack(spacing: 10) {
            if session.panel == .navigation {
                NavigationBanner(session: session)
                    .padding(.horizontal, session.settings.uiStyle.isLiquidGlass ? 14 : 12)
                    .padding(.top, 8)
            } else {
                HStack(alignment: .top) {
                    sourceBadge
                    Spacer()
                    MapsGlassContainer(style: session.settings.uiStyle, spacing: 10) {
                        VStack(spacing: 10) {
                            ProfileAvatarButton {
                                session.showProfileSheet = true
                            }
                            MapControlsPill(session: session)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }

            if let message = session.bannerMessage {
                BannerToast(message: message) {
                    session.clearBanner()
                }
                .id(message)
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: session.bannerMessage)
    }

    private var sourceBadge: some View {
        Button {
            session.showProfileSheet = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: session.settings.dataSource.symbolName)
                Text(session.settings.dataSource == .appleMapKit ? "MapKit" : L10n.amapShort)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .mapsChromeBackground(Capsule(), style: session.settings.uiStyle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.currentMapSource(session.settings.dataSource.title))
    }
}

struct BannerToast: View {
    let message: String
    var onDismiss: () -> Void
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(MapsTheme.blue)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .mapsChromeBackground(
            RoundedRectangle(cornerRadius: uiStyle.isLiquidGlass ? 18 : 14, style: .continuous),
            style: uiStyle,
            classicMaterial: .regularMaterial
        )
        .task(id: message) {
            try? await Task.sleep(nanoseconds: 4_200_000_000)
            guard !Task.isCancelled else { return }
            onDismiss()
        }
    }
}
