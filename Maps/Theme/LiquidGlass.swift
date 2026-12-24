import SwiftUI

private struct MapsUIStyleKey: EnvironmentKey {
    static let defaultValue: UIStyle = .liquidGlass27
}

extension EnvironmentValues {
    var mapsUIStyle: UIStyle {
        get { self[MapsUIStyleKey.self] }
        set { self[MapsUIStyleKey.self] = newValue }
    }
}

enum MapsChrome {
    static func sheetInsets(for style: UIStyle) -> EdgeInsets {
        style.isLiquidGlass
            ? EdgeInsets(top: 0, leading: 10, bottom: 8, trailing: 10)
            : EdgeInsets()
    }
}

struct MapsChromeBackground<S: InsettableShape>: ViewModifier {
    var style: UIStyle
    var shape: S
    var classicMaterial: Material
    var interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if style.isLiquidGlass {
            content.modifier(LiquidGlassBackground(shape: shape, interactive: interactive))
        } else {
            content
                .background(classicMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        }
    }
}

struct LiquidGlassBackground<S: InsettableShape>: ViewModifier {
    var shape: S
    var interactive: Bool
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(nativeGlass, in: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.42 : 0.78),
                                Color.white.opacity(colorScheme == .dark ? 0.10 : 0.18),
                                Color.white.opacity(colorScheme == .dark ? 0.22 : 0.40)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
                    .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.38 : 0.16), radius: 18, y: 8)
        } else {
            content
                .background { CustomLiquidGlassFill(shape: shape) }
        }
    }

    @available(iOS 26.0, *)
    private var nativeGlass: Glass {
        interactive ? Glass.regular.interactive() : Glass.regular
    }
}

struct CustomLiquidGlassFill<S: InsettableShape>: View {
    var shape: S
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        shape
            .fill(.ultraThinMaterial)
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.20 : 0.50),
                            Color.white.opacity(colorScheme == .dark ? 0.06 : 0.14),
                            Color.white.opacity(colorScheme == .dark ? 0.02 : 0.05)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.58 : 0.94),
                            Color.white.opacity(0.16),
                            Color.white.opacity(colorScheme == .dark ? 0.30 : 0.52)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.15
                )
            }
            .overlay(alignment: .top) {
                shape
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(colorScheme == .dark ? 0.24 : 0.58), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .padding(1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.18), radius: 18, y: 8)
            .shadow(color: .white.opacity(colorScheme == .dark ? 0.05 : 0.38), radius: 1, y: -0.5)
    }
}

struct MapsGlassContainer<Content: View>: View {
    var style: UIStyle
    var spacing: CGFloat
    @ViewBuilder var content: () -> Content

    @ViewBuilder
    var body: some View {
        if style.isLiquidGlass, #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

extension View {
    func mapsChromeBackground<S: InsettableShape>(
        _ shape: S,
        style: UIStyle,
        classicMaterial: Material = .ultraThinMaterial,
        interactive: Bool = true
    ) -> some View {
        modifier(
            MapsChromeBackground(
                style: style,
                shape: shape,
                classicMaterial: classicMaterial,
                interactive: interactive
            )
        )
    }

    func mapsSheetBackground(style: UIStyle) -> some View {
        modifier(MapsSheetBackgroundModifier(style: style))
    }
}

private struct MapsSheetBackgroundModifier: ViewModifier {
    var style: UIStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        if style.isLiquidGlass {
            content
                .mapsChromeBackground(
                    RoundedRectangle(cornerRadius: MapsTheme.glassSheetCorner, style: .continuous),
                    style: style,
                    classicMaterial: .regularMaterial,
                    interactive: false
                )
        } else {
            content
                .background(.regularMaterial)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: MapsTheme.sheetCorner,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: MapsTheme.sheetCorner,
                        style: .continuous
                    )
                )
                .shadow(color: .black.opacity(0.16), radius: 18, y: -4)
        }
    }
}
