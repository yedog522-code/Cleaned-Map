import SwiftUI

struct ProfileAvatarButton: View {
    var action: () -> Void
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.35, green: 0.62, blue: 1.0), Color(red: 0.18, green: 0.38, blue: 0.92)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "person.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)
            .overlay(Circle().stroke(.white.opacity(uiStyle.isLiquidGlass ? 0.85 : 0.7), lineWidth: uiStyle.isLiquidGlass ? 1.8 : 1.5))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            .padding(uiStyle.isLiquidGlass ? 4 : 0)
            .mapsChromeBackground(Circle(), style: uiStyle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.profileAndSettings)
    }
}

struct MapControlsPill: View {
    @Bindable var session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        VStack(spacing: 0) {
            Button {
                session.showStyleSheet = true
            } label: {
                Image(systemName: session.visualStyle == .satellite ? "globe.americas.fill" : "map")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(L10n.mapStyle)

            Divider().frame(width: 28)

            Button {
                session.recenterOnUser()
            } label: {
                Image(systemName: locationSymbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(session.followMode == .none ? Color.primary : MapsTheme.blue)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(L10n.locate)
        }
        .mapsChromeBackground(
            RoundedRectangle(
                cornerRadius: uiStyle.isLiquidGlass ? MapsTheme.glassPillCorner : MapsTheme.pillCorner,
                style: .continuous
            ),
            style: uiStyle
        )
    }

    private var locationSymbol: String {
        switch session.followMode {
        case .none: return "location"
        case .follow: return "location.fill"
        case .heading: return "location.north.line.fill"
        }
    }
}

struct MapStyleSheet: View {
    @Bindable var session: MapSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.mapStyle)
                    .font(.title3.weight(.semibold))

                HStack(spacing: 12) {
                    ForEach(MapVisualStyle.allCases) { style in
                        Button {
                            session.applyVisualStyle(style)
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(styleFill(style))
                                        .frame(height: 72)
                                    Image(systemName: style.symbolName)
                                        .font(.title2)
                                        .foregroundStyle(style == .satellite ? .white : .primary)
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(session.visualStyle == style ? MapsTheme.blue : Color.clear, lineWidth: 3)
                                )
                                Text(style.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(session.visualStyle == style ? MapsTheme.blue : .primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Toggle(isOn: $session.is3D) {
                    Label(session.is3D ? L10n.map3D : L10n.map2D, systemImage: session.is3D ? "view.3d" : "square")
                }
                .onChange(of: session.is3D) { _, _ in
                    session.applyPitch()
                }
                .padding(.top, 4)

                Spacer()
            }
            .padding(20)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(session.settings.uiStyle.isLiquidGlass ? .hidden : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.done) { dismiss() }
                }
            }
        }
    }

    private func styleFill(_ style: MapVisualStyle) -> Color {
        switch style {
        case .standard: return Color(red: 0.86, green: 0.91, blue: 0.84)
        case .driving: return Color(red: 0.90, green: 0.90, blue: 0.92)
        case .transit: return Color(red: 0.82, green: 0.88, blue: 0.95)
        case .satellite: return Color(red: 0.18, green: 0.28, blue: 0.22)
        }
    }
}
