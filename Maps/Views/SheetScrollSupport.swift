import SwiftUI

private struct SheetKeyboardVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var sheetKeyboardVisible: Bool {
        get { self[SheetKeyboardVisibleKey.self] }
        set { self[SheetKeyboardVisibleKey.self] = newValue }
    }
}

extension View {
    /// Fires only when the scroll view crosses the top threshold, not on every pixel.
    func mapsSheetScrollContainer(detent: SheetDetent, scrollAtTop: Binding<Bool>) -> some View {
        modifier(MapsSheetScrollContainerModifier(detent: detent, scrollAtTop: scrollAtTop))
    }
}

private struct MapsSheetScrollContainerModifier: ViewModifier {
    let detent: SheetDetent
    @Binding var scrollAtTop: Bool
    @Environment(\.sheetKeyboardVisible) private var keyboardVisible

    func body(content: Content) -> some View {
        content
            .scrollDisabled(detent != .large && !keyboardVisible)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top <= 1
            } action: { _, isAtTop in
                if scrollAtTop.wrappedValue != isAtTop {
                    scrollAtTop.wrappedValue = isAtTop
                }
            }
    }
}
